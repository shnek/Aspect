import Foundation

// MARK: - MockURLProtocol

/// A URLProtocol subclass that intercepts all requests in a test URLSession.
///
/// Set `requestHandler` before making a request; the closure receives the
/// outgoing URLRequest and either returns stubbed (Data, HTTPURLResponse) or
/// throws to simulate a transport-level failure.
final class MockURLProtocol: URLProtocol {

    // MARK: - Static Configuration

    /// Set this in each test before issuing a request.
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (Data, HTTPURLResponse))?

    // MARK: - URLProtocol overrides

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.requestHandler else {
            client?.urlProtocol(self, didFailWithError: MockURLProtocolError.noHandlerSet)
            return
        }
        do {
            let (data, response) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - MockURLProtocolError

enum MockURLProtocolError: Error {
    case noHandlerSet
}

// MARK: - URLSession + MockURLProtocol

extension URLSession {
    /// Creates a URLSession whose requests are intercepted by `MockURLProtocol`.
    static func makeMock() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }
}
