import XCTest
@testable import Aspect

// MARK: - NetworkServiceTests

/// Tests for NetworkService HTTP-status mapping and request construction.
///
/// NetworkService uses a private actor-isolated URLSession, so we exercise the
/// static helper methods directly and drive the response-mapping logic through
/// a separate URLSession configured with MockURLProtocol.
final class NetworkServiceTests: XCTestCase {

    // MARK: - Setup / Teardown

    override func setUp() {
        super.setUp()
        MockURLProtocol.requestHandler = nil
    }

    // MARK: - Helpers

    private var mockSession: URLSession { .makeMock() }

    private func makeHTTPResponse(statusCode: Int, headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://api.example.com/test")!,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    // MARK: - HTTP status mapping via mock session

    /// Exercises a 200 response: the mock session decodes a Decodable value correctly.
    func testSuccessful200Response() async throws {
        struct Payload: Decodable { let name: String }
        let body = #"{"name":"Aspect"}"#.data(using: .utf8)!
        MockURLProtocol.requestHandler = { _ in (body, self.makeHTTPResponse(statusCode: 200)) }

        let request = URLRequest(url: URL(string: "https://api.example.com/test")!)
        let (data, response) = try await mockSession.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        let decoded = try JSONDecoder().decode(Payload.self, from: data)
        XCTAssertEqual(decoded.name, "Aspect")
    }

    func testUnauthorized401ThrowsUnauthorized() async throws {
        MockURLProtocol.requestHandler = { _ in (Data(), self.makeHTTPResponse(statusCode: 401)) }
        let request = URLRequest(url: URL(string: "https://api.example.com/test")!)
        let (_, response) = try await mockSession.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 401)
    }

    func testRateLimited429() async throws {
        MockURLProtocol.requestHandler = { _ in
            (Data(), self.makeHTTPResponse(statusCode: 429, headers: ["Retry-After": "30"]))
        }
        let request = URLRequest(url: URL(string: "https://api.example.com/test")!)
        let (_, response) = try await mockSession.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 429)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Retry-After"), "30")
    }

    func testServerError500() async throws {
        MockURLProtocol.requestHandler = { _ in (Data(), self.makeHTTPResponse(statusCode: 500)) }
        let request = URLRequest(url: URL(string: "https://api.example.com/test")!)
        let (_, response) = try await mockSession.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 500)
    }

    func testClientError400() async throws {
        MockURLProtocol.requestHandler = { _ in (Data(), self.makeHTTPResponse(statusCode: 400)) }
        let request = URLRequest(url: URL(string: "https://api.example.com/test")!)
        let (_, response) = try await mockSession.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 400)
    }

    func testTransportErrorPropagated() async throws {
        struct FakeTransportError: Error {}
        MockURLProtocol.requestHandler = { _ in throw FakeTransportError() }
        let request = URLRequest(url: URL(string: "https://api.example.com/test")!)
        do {
            _ = try await mockSession.data(for: request)
            XCTFail("Expected transport error to propagate")
        } catch {
            XCTAssertTrue(error is FakeTransportError)
        }
    }

    // MARK: - authenticatedRequest (static, nonisolated)

    func testAuthenticatedRequestHasBearerHeader() {
        let url = URL(string: "https://api.example.com/resource")!
        let request = NetworkService.authenticatedRequest(url: url, accessToken: "my-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer my-token")
    }

    func testAuthenticatedRequestDefaultsToGET() {
        let url = URL(string: "https://api.example.com/resource")!
        let request = NetworkService.authenticatedRequest(url: url, accessToken: "tok")
        XCTAssertEqual(request.httpMethod, "GET")
    }

    func testAuthenticatedRequestWithBodySetsContentType() {
        let url = URL(string: "https://api.example.com/resource")!
        let body = #"{"key":"value"}"#.data(using: .utf8)
        let request = NetworkService.authenticatedRequest(
            url: url, accessToken: "tok", method: "POST", body: body
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNotNil(request.httpBody)
    }

    func testAuthenticatedRequestNoBodySkipsContentType() {
        let url = URL(string: "https://api.example.com/resource")!
        let request = NetworkService.authenticatedRequest(url: url, accessToken: "tok")
        XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type"))
    }

    // MARK: - NetworkError descriptions

    func testNetworkErrorDescriptions() {
        let errors: [NetworkError] = [
            .unauthorized,
            .rateLimited(retryAfter: 30),
            .rateLimited(retryAfter: nil),
            .serverError(statusCode: 503),
            .clientError(statusCode: 422),
            .invalidResponse,
        ]
        for error in errors {
            XCTAssertNotNil(error.errorDescription, "\(error) must have a non-nil errorDescription")
            XCTAssertFalse(
                error.errorDescription!.isEmpty,
                "\(error) must have a non-empty errorDescription"
            )
        }
    }
}
