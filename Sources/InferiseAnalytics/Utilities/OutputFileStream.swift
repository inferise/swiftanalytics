//
//  OutputFileStream.swift
//
//
//  Created by Brandon Sneed on 10/15/22.
//

import Foundation

/** C style output filestream ----------------- */

#if os(Linux)
    import Glibc
#elseif os(Windows)
    import WinSDK
#else
    import Darwin.C
#endif

/// Lightweight file writer backed by `FileHandle` for appending event payloads to disk.
class OutputFileStream {
    enum OutputStreamError: Error {
        case invalidPath(String)
        case unableToOpen(String)
        case unableToWrite(String)
        case unableToCreate(String)
        case unableToClose(String)
    }

    /// Active writable file handle, or `nil` when closed.
    var fileHandle: FileHandle?
    /// Destination file URL managed by this stream.
    let fileURL: URL

    /// Creates a new stream targeting the specified file URL.
    /// - Parameter fileURL: File path to open or create.
    init(fileURL: URL) throws {
        self.fileURL = fileURL
        let path = fileURL.path
        guard path.isEmpty == false else { throw OutputStreamError.invalidPath(path) }
    }

    /// Create attempts to create + open
    func create() throws {
        let path = self.fileURL.path
        if FileManager.default.fileExists(atPath: path) {
            throw OutputStreamError.unableToCreate(path)
        } else {
            let created = FileManager.default.createFile(atPath: self.fileURL.path, contents: nil)
            if created == false {
                throw OutputStreamError.unableToCreate(path)
            } else {
                try self.open()
            }
        }
    }

    /// Open simply opens the file, no attempt at creation is made.
    func open() throws {
        if self.fileHandle != nil {
            return
        }
        do {
            self.fileHandle = try FileHandle(forWritingTo: self.fileURL)
            if #available(iOS 13.4, macOS 10.15.4, tvOS 13.4, *) {
                do {
                    _ = try self.fileHandle?.seekToEnd()
                } catch {
                    Analytics.inferiseLog(message: "Failed to seek to end of \(self.fileURL.path): \(error)", kind: .debug)
                }
            } else if #available(tvOS 13.0, *) {
                do {
                    try self.fileHandle?.seek(toOffset: .max)
                } catch {
                    Analytics.inferiseLog(message: "Failed to seek \(self.fileURL.path) to end offset: \(error)", kind: .debug)
                }
            } else {
                // unsupported
                throw OutputStreamError.unableToOpen(self.fileURL.path)
            }
        } catch {
            throw OutputStreamError.unableToOpen(self.fileURL.path)
        }
    }

    /// Writes raw bytes to the currently open file handle.
    /// - Parameter data: Data buffer to write.
    func write(_ data: Data) throws {
        guard data.isEmpty == false else { return }
        if #available(macOS 10.15.4, iOS 13.4, macCatalyst 13.4, tvOS 13.4, watchOS 6.2, *) {
            do {
                try self.fileHandle?.write(contentsOf: data)
            } catch {
                throw OutputStreamError.unableToWrite(self.fileURL.path)
            }
        } else {
            // Fallback on earlier versions
            self.fileHandle?.write(data)
        }
    }

    /// Encodes a string as UTF-8 and writes it to the file stream.
    /// - Parameter string: String content to write.
    func write(_ string: String) throws {
        guard string.isEmpty == false else { return }
        if let data = string.data(using: .utf8) {
            try self.write(data)
        }
    }

    /// Synchronizes pending writes and closes the underlying file handle.
    func close() throws {
        do {
            let existing = self.fileHandle
            self.fileHandle = nil
            if #available(tvOS 13.0, *) {
                try existing?.synchronize() // this might be overkill, but JIC.
                try existing?.close()
            } else {
                // Fallback on earlier versions
                existing?.synchronizeFile()
                existing?.closeFile()
            }
        } catch {
            throw OutputStreamError.unableToClose(self.fileURL.path)
        }
    }
}
