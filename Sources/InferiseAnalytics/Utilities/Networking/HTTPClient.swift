//
//  HTTPClient.swift
//  InferiseAnalytics
//
//  Created by Cody Garvin on 12/28/20.
//

import Foundation
#if os(Linux) || os(Windows)
    import FoundationNetworking
#endif

public enum HTTPClientErrors: Error {
    case badSession
    case failedToOpenBatch
    case statusCode(code: Int)
    case unknown(error: Error)
    case rateLimited
    case badRequest
}

/// HTTP client responsible for uploading event batches and fetching remote settings.
public class HTTPClient {
    // Inferise ingest. Both hosts are the same service: `ingestURL(for:path:)`
    // builds "https://<host><path>", and the two paths (`/b` for batch upload,
    // `/projects/<writeKey>/settings` for settings) are distinct, so one API
    // Gateway serves both. The `/v1` prefix lives in the host string.
    //
    // This should resolve to the aws-analytics stack — either via a custom domain
    // or by replacing these with the stack's `ApiUrl` output. Overridable per
    // instance with `Configuration.apiHost(_:)` / `.cdnHost(_:)`, and remotely via
    // the `apiHost` field of the settings response (see InferiseDestination.update).
    private static let defaultAPIHost = "events.inferise.com/v1"
    private static let defaultCDNHost = "events.inferise.com/v1"

    /// Underlying HTTP session used to execute network requests.
    var session: any HTTPSession
    private var apiHost: String
    private var apiKey: String
    private var cdnHost: String

    private weak var analytics: Analytics?

    private var retryStateMachine: RetryStateMachine?
    private var retryState: RetryState
    private let timeProvider: TimeProvider

    /// Initializes an HTTP client bound to an analytics instance and optional clock provider.
    init(analytics: Analytics, timeProvider: TimeProvider = SystemTimeProvider()) {
        self.analytics = analytics

        self.apiKey = analytics.configuration.values.writeKey
        self.apiHost = analytics.configuration.values.apiHost
        self.cdnHost = analytics.configuration.values.cdnHost

        self.session = analytics.configuration.values.httpSession()
        self.timeProvider = timeProvider

        // Initialize retry system if httpConfig provided
        if let httpConfig = analytics.configuration.values.httpConfig {
            self.retryStateMachine = RetryStateMachine(config: httpConfig, timeProvider: timeProvider)
            self.retryState = analytics.storage.loadRetryState()
        } else {
            self.retryStateMachine = nil
            self.retryState = RetryState() // Legacy mode
        }
    }

    /// Constructs an HTTPS endpoint URL from a host and relative path.
    func ingestURL(for host: String, path: String) -> URL? {
        let urlString = "https://\(host)\(path)"
        let result = URL(string: urlString)
        return result
    }

    /// Starts an upload of events. Responds appropriately if successful or not. If not, lets the respondant
    /// know if the task should be retried or not based on the response.
    /// - Parameters:
    ///   - key: The write key the events are assocaited with.
    ///   - batch: The array of the events, considered a batch of events.
    ///   - completion: The closure executed when done. Passes if the task should be retried or not if failed.
    @discardableResult
    func startBatchUpload(writeKey: String, batch: URL, completion: @escaping (_ result: Result<Bool, Error>) -> Void) -> (any DataTask)? {
        guard let uploadURL = ingestURL(for: apiHost, path: "/b") else {
            self.analytics?.reportInternalError(HTTPClientErrors.failedToOpenBatch)
            completion(.failure(HTTPClientErrors.failedToOpenBatch))
            return nil
        }

        // Check if we should upload this batch
        if let stateMachine = retryStateMachine {
            let (decision, updatedState) = stateMachine.shouldUploadBatch(state: self.retryState, batchFile: batch.lastPathComponent)
            self.retryState = updatedState
            self.analytics?.storage.saveRetryState(self.retryState)

            switch decision {
            case .skipAllBatches, .skipThisBatch:
                completion(.failure(HTTPClientErrors.rateLimited))
                return nil
            case .dropBatch:
                self.analytics?.reportInternalError(AnalyticsError.batchUploadFail(AnalyticsError.networkServerRejected(nil, 0)))
                completion(.failure(HTTPClientErrors.badRequest))
                return nil
            case .proceed:
                break // Continue with upload
            }
        }

        var urlRequest = configuredRequest(for: uploadURL, method: "POST")

        let batchFileName = batch.lastPathComponent

        // Add X-Retry-Count header
        if let stateMachine = retryStateMachine {
            let retryCount = stateMachine.getRetryCount(state: self.retryState, batchFile: batchFileName)
            if retryCount > 0 {
                urlRequest.addValue("\(retryCount)", forHTTPHeaderField: "X-Retry-Count")
            }
        }

        let dataTask = self.session.uploadTask(with: urlRequest, fromFile: batch) { [weak self] data, response, error in
            guard let self else { return }
            self.handleResponse(data: data, response: response, error: error, url: uploadURL, batchFile: batchFileName, completion: completion)
        }

        dataTask.resume()
        return dataTask
    }

    /// Starts an upload of events. Responds appropriately if successful or not. If not, lets the respondant
    /// know if the task should be retried or not based on the response.
    /// - Parameters:
    ///   - key: The write key the events are assocaited with.
    ///   - batch: The array of the events, considered a batch of events.
    ///   - completion: The closure executed when done. Passes if the task should be retried or not if failed.
    @discardableResult
    func startBatchUpload(writeKey: String, data: Data, batchId: String, completion: @escaping (_ result: Result<Bool, Error>) -> Void) -> (any UploadTask)? {
        guard let uploadURL = ingestURL(for: apiHost, path: "/b") else {
            self.analytics?.reportInternalError(HTTPClientErrors.failedToOpenBatch)
            completion(.failure(HTTPClientErrors.failedToOpenBatch))
            return nil
        }

        var urlRequest = configuredRequest(for: uploadURL, method: "POST")

        // Add X-Retry-Count header
        if let stateMachine = retryStateMachine {
            let retryCount = stateMachine.getRetryCount(state: self.retryState, batchFile: batchId)
            if retryCount > 0 {
                urlRequest.addValue("\(retryCount)", forHTTPHeaderField: "X-Retry-Count")
            }
        }

        let dataTask = self.session.uploadTask(with: urlRequest, from: data) { [weak self] data, response, error in
            guard let self else { return }
            self.handleResponse(data: data, response: response, error: error, url: uploadURL, batchFile: batchId, completion: completion)
        }

        dataTask.resume()
        return dataTask
    }

    private func extractRetryAfter(from response: HTTPURLResponse) -> Int? {
        response.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
    }

    private func handleResponse(data: Data?, response: URLResponse?, error: Error?, url: URL?, batchFile: String, completion: @escaping (_ result: Result<Bool, Error>) -> Void) {
        if let error {
            self.analytics?.log(message: "Error uploading request \(error.localizedDescription).")
            self.analytics?.reportInternalError(AnalyticsError.networkUnknown(url, error))
            completion(.failure(HTTPClientErrors.unknown(error: error)))
        } else if let httpResponse = response as? HTTPURLResponse {
            // Update retry state after response
            if let stateMachine = retryStateMachine {
                let responseInfo = ResponseInfo(
                    statusCode: httpResponse.statusCode,
                    retryAfterSeconds: self.extractRetryAfter(from: httpResponse),
                    batchFile: batchFile,
                    currentTime: self.timeProvider.now()
                )
                let newState = stateMachine.handleResponse(state: self.retryState, response: responseInfo)

                // Log when Retry-After triggers a new pipeline pause
                if let retryAfterSeconds = responseInfo.retryAfterSeconds,
                   newState.pipelineState == .rateLimited,
                   retryState.pipelineState != .rateLimited {
                    let waitUntil = newState.waitUntilTime.map { Date(timeIntervalSince1970: $0).description } ?? "unknown"
                    Analytics.inferiseLog(message: "Retry-After (\(retryAfterSeconds)s) received on HTTP \(httpResponse.statusCode) — pausing pipeline until \(waitUntil)", kind: .warning)
                    self.analytics?.reportInternalError(AnalyticsError.networkServerLimited(url, httpResponse.statusCode))
                }

                self.retryState = newState
                self.analytics?.storage.saveRetryState(self.retryState)
            }

            switch httpResponse.statusCode {
            case 1..<300:
                completion(.success(true))
                return
            case 300..<400:
                self.analytics?.reportInternalError(AnalyticsError.networkUnexpectedHTTPCode(url, httpResponse.statusCode))
                completion(.failure(HTTPClientErrors.statusCode(code: httpResponse.statusCode)))
            case 429:
                self.analytics?.reportInternalError(AnalyticsError.networkServerLimited(url, httpResponse.statusCode))
                completion(.failure(HTTPClientErrors.statusCode(code: httpResponse.statusCode)))
            default:
                self.analytics?.reportInternalError(AnalyticsError.networkServerRejected(url, httpResponse.statusCode))
                completion(.failure(HTTPClientErrors.statusCode(code: httpResponse.statusCode)))
            }
        }
    }

    /// Fetches remote project settings for the specified write key.
    func settingsFor(writeKey: String, completion: @escaping (Bool, Settings?) -> Void) {
        guard let settingsURL = ingestURL(for: cdnHost, path: "/projects/\(writeKey)/settings") else {
            completion(false, nil)
            return
        }

        let urlRequest = configuredRequest(for: settingsURL, method: "GET")

        let dataTask = self.session.dataTask(with: urlRequest) { [weak self] data, response, error in
            if let error {
                self?.analytics?.reportInternalError(AnalyticsError.settingsFail(AnalyticsError.networkUnknown(settingsURL, error)))
                completion(false, nil)
                return
            }

            if let httpResponse = response as? HTTPURLResponse {
                if httpResponse.statusCode > 300 {
                    self?.analytics?.reportInternalError(AnalyticsError.settingsFail(AnalyticsError.networkUnexpectedHTTPCode(settingsURL, httpResponse.statusCode)))
                    completion(false, nil)
                    return
                }
            }

            guard let data else {
                self?.analytics?.reportInternalError(AnalyticsError.settingsFail(AnalyticsError.networkInvalidData))
                completion(false, nil)
                return
            }

            do {
                let responseJSON = try JSONDecoder.default.decode(Settings.self, from: data)
                completion(true, responseJSON)
            } catch {
                self?.analytics?.reportInternalError(AnalyticsError.settingsFail(AnalyticsError.jsonUnableToDeserialize(error)))
                completion(false, nil)
                return
            }
        }

        dataTask.resume()
    }

    /// Returns true if the given status code should cause the batch to be dropped (not retried).
    func shouldDropBatch(forStatusCode code: Int) -> Bool {
        self.retryStateMachine?.shouldDropBatch(statusCode: code) ?? (code == 400)
    }

    /// Check if a batch should be uploaded, and update retry state accordingly.
    func checkBatchUpload(batchId: String) -> UploadDecision {
        guard let stateMachine = retryStateMachine else { return .proceed }
        let (decision, updatedState) = stateMachine.shouldUploadBatch(state: self.retryState, batchFile: batchId)
        self.retryState = updatedState
        self.analytics?.storage.saveRetryState(self.retryState)
        return decision
    }

    deinit {
        // finish any tasks that may be processing
        session.finishTasksAndInvalidate()
    }
}

extension HTTPClient {
    /// Base64-encodes a write key for HTTP Basic authorization headers.
    static func authorizationHeaderForWriteKey(_ key: String) -> String {
        var returnHeader: String = ""
        let rawHeader = "\(key):"
        if let encodedRawHeader = rawHeader.data(using: .utf8) {
            returnHeader = encodedRawHeader.base64EncodedString(options: NSData.Base64EncodingOptions(rawValue: 0))
        }
        return returnHeader
    }

    /// Returns the default API host for batch event ingestion.
    static func getDefaultAPIHost() -> String {
        self.defaultAPIHost
    }

    /// Returns the default CDN host for settings downloads.
    static func getDefaultCDNHost() -> String {
        self.defaultCDNHost
    }

    /// Builds a `URLRequest` with standard analytics headers and optional user request customization.
    func configuredRequest(for url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = method
        request.addValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.addValue("inferise-swift/\(Analytics.version())", forHTTPHeaderField: "User-Agent")
        request.addValue("gzip", forHTTPHeaderField: "Accept-Encoding")

        if let requestFactory = analytics?.configuration.values.requestFactory {
            request = requestFactory(request)
        }

        return request
    }
}
