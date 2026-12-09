//
//  LineStream.swift
//
//
//  Created by Brandon Sneed on 11/30/23.
//

import Foundation

/// Shared constants used by ``LineStreamReader`` and ``LineStreamWriter``.
enum LineStreamConstants {
    /// UTF-8 newline delimiter separating written lines.
    static let delimiter = Data("\n".utf8)
}

/// Buffered line-by-line UTF-8 reader over a local file.
class LineStreamReader {
    /// Underlying read-only file handle.
    let fileHandle: FileHandle
    /// Number of bytes read per chunk when filling `buffer`.
    let bufferSize: Int
    /// Indicates whether end-of-file has been reached.
    var eof = false

    /// Internal byte buffer holding unread data fetched from disk.
    var buffer: Data

    /// Opens a line reader for `url`, creating the file if necessary.
    init?(url: URL, bufferSize: Int = 4096) {
        let validURL: URL
        do {
            validURL = try FileHandle.createIfNecessary(url: url)
        } catch {
            Analytics.inferiseLog(message: "Failed to create file for reading at \(url.path): \(error)", kind: .error)
            return nil
        }

        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forReadingFrom: validURL)
        } catch {
            Analytics.inferiseLog(message: "Failed to open file for reading at \(validURL.path): \(error)", kind: .error)
            return nil
        }

        self.fileHandle = fileHandle
        self.bufferSize = bufferSize
        self.buffer = Data(capacity: bufferSize)
    }

    deinit {
        fileHandle.closeFile()
    }

    /// Rewinds the file handle to byte offset zero and clears the internal read buffer.
    func reset() {
        self.fileHandle.seek(toFileOffset: 0)
        self.buffer.removeAll(keepingCapacity: true)
        self.eof = false
    }

    /// Reads and returns the next newline-delimited UTF-8 line, or `nil` at end-of-file.
    func readLine() -> String? {
        if self.eof {
            return nil
        }

        repeat {
            if let range = buffer.range(of: LineStreamConstants.delimiter, options: [], in: buffer.startIndex..<buffer.endIndex) {
                let subData = self.buffer.subdata(in: self.buffer.startIndex..<range.lowerBound)
                let line = String(data: subData, encoding: .utf8)
                self.buffer.replaceSubrange(self.buffer.startIndex..<range.upperBound, with: [])
                return line
            } else {
                let tempData = self.fileHandle.readData(ofLength: self.bufferSize)
                if tempData.isEmpty {
                    self.eof = true
                    return (!self.buffer.isEmpty) ? String(data: self.buffer, encoding: .utf8) : nil
                }
                self.buffer.append(tempData)
            }
        } while true
    }
}

/// Append-only line writer that tracks total bytes written to a local file.
class LineStreamWriter {
    /// Underlying read-write file handle positioned at the end of the file.
    let fileHandle: FileHandle
    /// Destination file URL managed by this writer.
    let url: URL
    /// Cumulative number of bytes currently present in the file.
    var bytesWritten: UInt64 = 0

    /// Opens a line writer for `url`, creating the file if necessary and seeking to its end.
    init?(url: URL) {
        self.url = url
        let validURL: URL
        do {
            validURL = try FileHandle.createIfNecessary(url: url)
        } catch {
            Analytics.inferiseLog(message: "Failed to create file for writing at \(url.path): \(error)", kind: .error)
            return nil
        }

        let fileHandle: FileHandle
        do {
            fileHandle = try FileHandle(forUpdating: validURL)
        } catch {
            Analytics.inferiseLog(message: "Failed to open file for updating at \(validURL.path): \(error)", kind: .error)
            return nil
        }

        self.fileHandle = fileHandle

        self.reset()
    }

    deinit {
        if #available(tvOS 13.0, *) {
            do {
                try fileHandle.synchronize() // this might be overkill, but JIC.
            } catch {
                Analytics.inferiseLog(message: "Failed to synchronize file handle for \(url.path): \(error)", kind: .debug)
            }
            do {
                try fileHandle.close()
            } catch {
                Analytics.inferiseLog(message: "Failed to close file handle for \(url.path): \(error)", kind: .debug)
            }
        } else {
            // Fallback on earlier versions
            fileHandle.synchronizeFile()
            fileHandle.closeFile()
        }
    }

    /// Seeks to the end of the file and refreshes `bytesWritten` from on-disk file attributes.
    func reset() {
        if #available(iOS 13.4, macOS 10.15.4, tvOS 13.4, *) {
            do {
                _ = try self.fileHandle.seekToEnd()
            } catch {
                Analytics.inferiseLog(message: "Failed to seek to end of \(self.url.path): \(error)", kind: .debug)
            }
        } else if #available(tvOS 13.0, *) {
            do {
                try self.fileHandle.seek(toOffset: .max)
            } catch {
                Analytics.inferiseLog(message: "Failed to seek \(self.url.path) to end offset: \(error)", kind: .debug)
            }
        }

        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: self.url.path)
            guard let size = attrs[FileAttributeKey.size] as? Int else {
                #if DEBUG
                    assertionFailure("Unable to get the size of \(self.url)")
                #endif
                return
            }
            self.bytesWritten = UInt64(size)
        } catch {
            Analytics.inferiseLog(message: "Failed to read file size for \(self.url.path): \(error)", kind: .debug)
        }
    }

    /// Encodes `str` with a trailing newline as UTF-8 and appends it to the file.
    func writeLine(_ str: String) throws {
        var data = str.data(using: .utf8)
        data?.append(LineStreamConstants.delimiter)
        guard let data else { return }
        if #available(macOS 10.15.4, iOS 13.4, macCatalyst 13.4, tvOS 13.4, watchOS 6.2, *) {
            do {
                try self.fileHandle.write(contentsOf: data)
                self.bytesWritten += UInt64(data.count)
            } catch {
                throw error
            }
        } else {
            // Fallback on earlier versions
            self.fileHandle.write(data)
            self.bytesWritten += UInt64(data.count)
        }
    }
}
