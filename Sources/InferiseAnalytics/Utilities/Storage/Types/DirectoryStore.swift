//
//  DirectoryStore.swift
//
//
//  Created by Brandon Sneed on 3/2/24.
//

import Foundation

public class DirectoryStore: DataStore {
    static var fileValidator: ((URL) -> Void)?

    public typealias StoreConfiguration = Configuration

    public struct Configuration {
        let writeKey: String
        let storageLocation: URL
        let baseFilename: String
        let maxFileSize: Int
        let indexKey: String

        public init(writeKey: String, storageLocation: URL, baseFilename: String, maxFileSize: Int, indexKey: String) {
            self.writeKey = writeKey
            self.storageLocation = storageLocation
            self.baseFilename = baseFilename
            self.maxFileSize = maxFileSize
            self.indexKey = indexKey
        }
    }

    /// Files currently in the storage directory, or empty if it cannot be read.
    ///
    /// Both `hasData` and `count` derive from this. `swiftlint --fix` rewrote
    /// `hasData` to `!isEmpty` on the assumption that a type exposing `count`
    /// also exposes `isEmpty`, which broke the build; routing both through a
    /// collection makes the `empty_count` rule satisfiable without that trap.
    private var files: [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: self.config.storageLocation,
                includingPropertiesForKeys: nil
            )
        } catch {
            Analytics.inferiseLog(message: "Unable to list storage directory \(self.config.storageLocation): \(error)", kind: .debug)
            return []
        }
    }

    /// Whether any stored data is present.
    public var hasData: Bool {
        !self.files.isEmpty
    }

    /// Number of files currently stored.
    public var count: Int {
        self.files.count
    }

    public var transactionType: DataTransactionType {
        .file
    }

    static let tempExtension = "temp"
    let config: Configuration
    var writer: LineStreamWriter?
    let userDefaults: UserDefaults

    public required init(configuration: Configuration) {
        do {
            try FileManager.default.createDirectory(at: configuration.storageLocation, withIntermediateDirectories: true)
        } catch {
            Analytics.inferiseLog(message: "Unable to create storage directory \(configuration.storageLocation): \(error)", kind: .error)
        }
        self.config = configuration
        let suiteName = "com.inferise.storage.\(self.config.writeKey)"
        if let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.userDefaults = suiteDefaults
        } else {
            Analytics.inferiseLog(message: "Unable to create UserDefaults suite \(suiteName); falling back to .standard", kind: .warning)
            self.userDefaults = .standard
        }
    }

    public func reset() {
        let files = sortedFiles(includeUnfinished: true)
        self.remove(data: files)
    }

    public func append(data: RawEvent) {
        let started = startFileIfNeeded()
        guard let writer else { return }

        let line = data.toString()

        // check if we're good on size ...
        if writer.bytesWritten >= self.config.maxFileSize {
            // it's too big, end it.
            finishFile()
            // start over with the data we not writing.
            self.append(data: data)
            return
        }

        do {
            if started {
                try writer.writeLine(line)
            } else {
                try writer.writeLine("," + line)
            }
        } catch {
            Analytics.inferiseLog(message: "Failed to write event to directory store: \(error)", kind: .error)
        }
    }

    public func fetch(count: Int?, maxBytes: Int?, offset: Int = 0) -> DataResult? {
        if self.writer != nil {
            finishFile()
        }
        let sorted = sortedFiles()
        var data = sorted

        if let maxBytes {
            data = upToSize(max: UInt64(maxBytes), files: data)
        }

        if let count, count <= data.count {
            data = Array(data[0..<count])
        }

        if !data.isEmpty {
            return DataResult(dataFiles: data, removable: data)
        }
        return nil
    }

    public func remove(data: [DataStore.ItemID]) {
        guard let urls = data as? [URL] else { return }
        for file in urls {
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                Analytics.inferiseLog(message: "Failed to remove batch file \(file): \(error)", kind: .error)
            }
        }
    }
}

extension DirectoryStore {
    /// Returns stored batch files sorted lexicographically by filename.
    func sortedFiles(includeUnfinished: Bool = false) -> [URL] {
        let allFiles: [URL]
        do {
            allFiles = try FileManager.default.contentsOfDirectory(at: self.config.storageLocation, includingPropertiesForKeys: nil)
        } catch {
            Analytics.inferiseLog(message: "Failed to enumerate batch files in \(self.config.storageLocation): \(error)", kind: .debug)
            return []
        }
        let files = allFiles.filter { file in
            if includeUnfinished {
                return true
            }
            return file.pathExtension == Self.tempExtension
        }
        let sorted = files.sorted { left, right in
            left.lastPathComponent < right.lastPathComponent
        }
        return sorted
    }

    /// Selects a subset of `files` whose cumulative size stays strictly below `max` bytes.
    func upToSize(max: UInt64, files: [URL]) -> [URL] {
        var result = [URL]()
        var accumulatedSize: UInt64 = 0

        for file in files {
            do {
                let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
                guard let fileSize = attrs[FileAttributeKey.size] as? Int else { continue }
                let size = UInt64(fileSize)
                if accumulatedSize + size < max {
                    result.append(file)
                    accumulatedSize += size
                }
            } catch {
                Analytics.inferiseLog(message: "Failed to read attributes for batch file \(file.path): \(error)", kind: .debug)
            }
        }
        return result
    }

    /// Opens or creates the active batch file writer if none is open, returning `true` when a brand-new file was started.
    @inline(__always)
    func startFileIfNeeded() -> Bool {
        guard writer == nil else { return false }
        let index = getIndex()
        let fileURL = self.config.storageLocation.appendingPathComponent("\(index)-\(self.config.baseFilename)")
        writer = LineStreamWriter(url: fileURL)
        if let writer, writer.bytesWritten == 0 {
            // Brand new file, write the batch header.
            let contents = "{ \"batch\": ["
            do {
                try writer.writeLine(contents)
            } catch {
                Analytics.inferiseLog(message: "Failed to write batch header to \(fileURL.path): \(error)", kind: .error)
            }
            return true
        }
        // File exists with content. Check if it was already finalized — this can happen
        // if the app was killed after finishFile() wrote the closing bracket but before
        // the rename to .temp succeeded. Appending to a finalized file corrupts the batch.
        if self.isFinalized(url: fileURL) {
            self.writer = nil
            incrementIndex()
            return self.startFileIfNeeded()
        }
        return false
    }

    /// Checks whether the batch file at `url` already ends with a finalized `sentAt` footer.
    func isFinalized(url: URL) -> Bool {
        guard let reader = LineStreamReader(url: url) else { return false }
        var lastLine: String?
        while let line = reader.readLine() {
            if !line.isEmpty {
                lastLine = line
            }
        }
        return lastLine?.contains("\"sentAt\"") == true
    }

    /// Writes the closing JSON batch footer, validates the file, renames it to `.temp`, and advances the file index.
    func finishFile() {
        guard let writer else {
            #if DEBUG
                assertionFailure("There's no working file!")
            #endif
            return
        }

        let sentAt = Date().iso8601()
        let fileEnding = "],\"sentAt\":\"\(sentAt)\",\"writeKey\":\"\(config.writeKey)\"}"
        do {
            try writer.writeLine(fileEnding)
        } catch {
            Analytics.inferiseLog(message: "Failed to write batch footer to \(writer.url.path): \(error)", kind: .error)
        }

        let url = writer.url

        // do validation before we rename to prevent the file disappearing out from under us.
        Self.fileValidator?(url)

        // move it to make availble for flushing ...
        let newURL = url.appendingPathExtension(Self.tempExtension)
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
        } catch {
            Analytics.inferiseLog(message: "Failed to finalize batch file \(url.path) -> \(newURL.path): \(error)", kind: .error)
        }
        self.writer = nil
        incrementIndex()
    }
}

extension DirectoryStore {
    /// Reads the current monotonically increasing batch file index from `UserDefaults`.
    func getIndex() -> Int {
        let index: Int = self.userDefaults.integer(forKey: self.config.indexKey)
        return index
    }

    /// Increments and persists the batch file index in `UserDefaults`.
    func incrementIndex() {
        let index: Int = self.userDefaults.integer(forKey: self.config.indexKey) + 1
        self.userDefaults.set(index, forKey: self.config.indexKey)
        self.userDefaults.synchronize()
    }
}
