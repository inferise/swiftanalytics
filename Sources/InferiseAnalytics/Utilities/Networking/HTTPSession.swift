import Foundation

#if os(Linux) || os(Windows)
    import FoundationNetworking
#endif

/// Minimal abstraction over a resumable HTTP data task.
public protocol DataTask {
    /// Current lifecycle state of the underlying task.
    var state: URLSessionTask.State { get }
    /// Starts or resumes execution of the task.
    func resume()
}

/// Minimal abstraction over a resumable HTTP upload task.
public protocol UploadTask: DataTask {}

/// Factory namespace for default ``HTTPSession`` configurations.
/// Consumers can extend this enum to provide custom session presets.
public enum HTTPSessions {
    /// Creates an ``HTTPSession`` backed by an ephemeral `URLSession`.
    /// - Returns: A configured `URLSession` instance.
    public static func urlSession() -> any HTTPSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 2
        #if DEBUG && !os(Linux) && !os(Windows)
            if isUnitTesting {
                configuration.protocolClasses = [BlockedUnitTestURLProtocol.self]
            }
        #endif
        let session = URLSession(configuration: configuration, delegate: nil, delegateQueue: nil)
        return session
    }
}

/// Networking session contract used by ``HTTPClient`` for batch uploads and settings fetches.
public protocol HTTPSession {
    /// Concrete data task type returned by ``dataTask(with:completionHandler:)``.
    associatedtype DataTaskType: DataTask
    /// Concrete upload task type returned by upload task factory methods.
    associatedtype UploadTaskType: UploadTask

    /// Creates an upload task streaming from a file URL.
    /// - Parameters:
    ///   - request: Outbound HTTP request.
    ///   - file: Local file URL containing the request body.
    ///   - completionHandler: Callback invoked when the upload completes.
    /// - Returns: A newly created upload task.
    func uploadTask(
        with request: URLRequest,
        fromFile file: URL,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void
    ) -> UploadTaskType

    /// Creates an upload task from in-memory body data.
    /// - Parameters:
    ///   - request: Outbound HTTP request.
    ///   - bodyData: Optional HTTP request payload.
    ///   - completionHandler: Callback invoked when the upload completes.
    /// - Returns: A newly created upload task.
    func uploadTask(
        with request: URLRequest,
        from bodyData: Data?,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void
    ) -> UploadTaskType

    /// Creates a data task for the specified request.
    /// - Parameters:
    ///   - request: Outbound HTTP request.
    ///   - completionHandler: Callback invoked when the request completes.
    /// - Returns: A newly created data task.
    func dataTask(
        with request: URLRequest,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void
    ) -> DataTaskType

    /// Invalidates the session after allowing outstanding tasks to finish.
    func finishTasksAndInvalidate()
}

#if DEBUG && !os(Linux) && !os(Windows)
    /// `URLProtocol` installed on default unit-test sessions so tests can never open live sockets.
    final class BlockedUnitTestURLProtocol: URLProtocol {
        /// Handler invoked whenever a unit test attempts an unstubbed outbound network request.
        /// Defaults to `assertionFailure` so missing `.blockNetworkEgress()` configuration fails fast.
        static var onBlockedRequest: ((URLRequest) -> Void)? = { request in
            let target = request.url?.absoluteString ?? "<nil>"
            assertionFailure(
                "Blocked live network request to \(target) during unit tests. "
                    + "Configure .blockNetworkEgress() or a mock .httpSession(...) in the test."
            )
        }

        override static func canInit(with request: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            Self.onBlockedRequest?(self.request)
            let error = NSError(
                domain: "com.inferise.analytics.unitTestNetworkBlocked",
                code: NSURLErrorNotConnectedToInternet,
                userInfo: [
                    NSLocalizedDescriptionKey: "Live network requests are blocked during unit tests.",
                ]
            )
            self.client?.urlProtocol(self, didFailWithError: error)
        }

        override func stopLoading() {}
    }
#endif
