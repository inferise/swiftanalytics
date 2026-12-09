//
//  DataStore.swift
//
//
//  Created by Brandon Sneed on 11/27/23.
//

import Foundation

/// Not a domain/API model -- this is the shape a storage fetch returns
/// (raw data, or file URLs, plus what's removable once uploaded). "DataModel"
/// would misdescribe it; the rule's \w+Result regex is aimed at that other
/// naming pattern, and this isn't an instance of it.
/// Container returned by ``DataStore/fetch(count:maxBytes:offset:)`` holding either raw batch data or file URLs.
public struct DataResult { // swiftlint:disable:this result_suffix_model
    /// Serialized batch payload when using an in-memory store.
    public let data: Data?
    /// Batch file URLs when using a file-backed store.
    public let dataFiles: [URL]?
    /// Identifiers of items or files that can be removed once uploaded.
    public let removable: [DataStore.ItemID]?

    /// Creates a result with optional raw data, file URLs, and removable identifiers.
    init(data: Data?, dataFiles: [URL]?, removable: [DataStore.ItemID]?) {
        self.data = data
        self.dataFiles = dataFiles
        self.removable = removable
    }

    /// Creates a data-backed fetch result.
    /// - Parameters:
    ///   - data: Serialized batch payload bytes.
    ///   - removable: Identifiers of items included in the batch.
    public init(data: Data?, removable: [DataStore.ItemID]?) {
        self.init(data: data, dataFiles: nil, removable: removable)
    }

    /// Creates a file-backed fetch result.
    /// - Parameters:
    ///   - dataFiles: File URLs containing finalized event batches.
    ///   - removable: Identifiers of files included in the result.
    public init(dataFiles: [URL]?, removable: [DataStore.ItemID]?) {
        self.init(data: nil, dataFiles: dataFiles, removable: removable)
    }
}

/// Describes how a ``DataStore`` delivers fetched event batches for upload.
public enum DataTransactionType {
    /// Batches are returned as in-memory `Data` buffers.
    case data
    /// Batches are returned as on-disk file URLs.
    case file
}

/// Storage backend contract for queuing, batching, and deleting outbound analytics events.
public protocol DataStore {
    /// Type-erased identifier used to remove previously fetched items.
    typealias ItemID = any Equatable
    /// Configuration type required to instantiate the store.
    associatedtype StoreConfiguration
    /// Whether the store currently contains any queued events or files.
    var hasData: Bool { get }
    /// Number of queued items or batch files currently stored.
    var count: Int { get }
    /// Delivery representation produced by ``fetch(count:maxBytes:offset:)``.
    var transactionType: DataTransactionType { get }
    /// Creates a store instance with the supplied configuration.
    init(configuration: StoreConfiguration)
    /// Deletes all queued data from the store.
    func reset()
    /// Appends a single analytics event to the store.
    func append(data: RawEvent)
    /// Fetches a batch of events constrained by optional count, byte limit, and offset.
    func fetch(count: Int?, maxBytes: Int?, offset: Int) -> DataResult?
    /// Removes items matching the supplied identifiers from the store.
    func remove(data: [ItemID])
}
