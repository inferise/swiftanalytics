import Foundation

// MARK: - Pipeline State

public enum PipelineState: String, Codable {
    case ready
    case rateLimited
}

// MARK: - Retry Behavior

public enum RetryBehavior: String, Codable {
    case retry
    case drop
}

// MARK: - Drop Reason

public enum DropReason: String, Codable {
    case maxRetriesExceeded
    case maxDurationExceeded
    case nonRetryableError
}

// MARK: - Upload Decision

/// Action the upload pipeline should take for a pending event batch.
public enum UploadDecision {
    /// Upload the batch immediately.
    case proceed
    /// Skip this batch for now because its per-batch backoff has not elapsed.
    case skipThisBatch
    /// Pause all batch uploads because the pipeline is globally rate-limited.
    case skipAllBatches
    /// Permanently discard the batch for the specified reason.
    case dropBatch(reason: DropReason)
}

// MARK: - Response Info

/// HTTP response metadata supplied to ``RetryStateMachine`` after an upload attempt.
public struct ResponseInfo {
    /// HTTP status code returned by the ingestion endpoint.
    public let statusCode: Int
    /// Optional server-supplied `Retry-After` delay in seconds.
    public let retryAfterSeconds: Int?
    /// Identifier of the batch file associated with this upload attempt.
    public let batchFile: String
    /// Timestamp (seconds since epoch) when the response was processed.
    public let currentTime: TimeInterval

    /// Creates response metadata for a completed batch upload attempt.
    /// - Parameters:
    ///   - statusCode: HTTP status code returned by the server.
    ///   - retryAfterSeconds: Parsed `Retry-After` delay in seconds, if present.
    ///   - batchFile: Batch filename associated with the upload.
    ///   - currentTime: Current timestamp in seconds since epoch.
    public init(statusCode: Int, retryAfterSeconds: Int?, batchFile: String, currentTime: TimeInterval) {
        self.statusCode = statusCode
        self.retryAfterSeconds = retryAfterSeconds
        self.batchFile = batchFile
        self.currentTime = currentTime
    }
}
