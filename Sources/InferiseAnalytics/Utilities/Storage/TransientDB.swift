//
//  TransientDB.swift
//
//
//  Created by Brandon Sneed on 11/27/23.
//
import Foundation

/// Serialized facade wrapping a ``DataStore`` for ordered event persistence and batch fetching.
public class TransientDB {
    /// our data store
    let store: any DataStore
    /// Serial dispatch queue preserving insertion order across store operations.
    let syncQueue = DispatchQueue(label: "transientDB.sync")
    private let asyncAppend: Bool

    /// Whether the underlying store currently holds any pending data.
    public var hasData: Bool {
        var result: Bool = false
        self.syncQueue.sync {
            result = self.store.hasData
        }
        return result
    }

    /// Number of items or files currently held in the underlying store.
    public var count: Int {
        var result: Int = 0
        self.syncQueue.sync {
            result = self.store.count
        }
        return result
    }

    /// Indicates whether fetched batches are delivered as in-memory `Data` or file URLs.
    public var transactionType: DataTransactionType {
        self.store.transactionType
    }

    /// Creates a new transient database backed by the provided ``DataStore``.
    /// - Parameters:
    ///   - store: Concrete storage implementation.
    ///   - asyncAppend: When `true`, appends execute asynchronously on the serial queue.
    public init(store: any DataStore, asyncAppend: Bool = true) {
        self.store = store
        self.asyncAppend = asyncAppend
    }

    /// Synchronously clears all stored data.
    public func reset() {
        self.syncQueue.sync {
            self.store.reset()
        }
    }

    /// Appends a single event to the underlying store.
    /// - Parameter data: Event to persist.
    public func append(data: RawEvent) {
        if self.asyncAppend {
            self.syncQueue.async { [weak self] in
                guard let self else { return }
                self.store.append(data: data)
            }
        } else {
            self.syncQueue.sync { [weak self] in
                guard let self else { return }
                self.store.append(data: data)
            }
        }
    }

    /// Synchronously fetches a batch of stored events bounded by optional count, byte size, and offset.
    /// - Parameters:
    ///   - count: Optional maximum number of items or files to fetch.
    ///   - maxBytes: Optional maximum byte size for the fetched batch.
    ///   - offset: Number of leading items to skip.
    /// - Returns: A ``DataResult`` if pending data exists, otherwise `nil`.
    public func fetch(count: Int? = nil, maxBytes: Int? = nil, offset: Int = 0) -> DataResult? {
        var result: DataResult?
        self.syncQueue.sync {
            result = self.store.fetch(count: count, maxBytes: maxBytes, offset: offset)
        }
        return result
    }

    /// Synchronously removes previously fetched items from the underlying store.
    /// - Parameter data: Identifiers of items or files to delete.
    public func remove(data: [DataStore.ItemID]) {
        self.syncQueue.sync {
            self.store.remove(data: data)
        }
    }
}
