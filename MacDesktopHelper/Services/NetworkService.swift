import Foundation

// MARK: - NetworkError

enum NetworkError: LocalizedError {
    case unauthorized
    case rateLimited(retryAfter: TimeInterval?)
    case serverError(statusCode: Int)
    case clientError(statusCode: Int)
    case decodingError(underlying: Error)
    case invalidResponse
    case transportError(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "The request was unauthorized. The access token may have expired."
        case .rateLimited(let retryAfter):
            if let delay = retryAfter {
                return "Rate limited. Retry after \(Int(delay)) seconds."
            }
            return "Rate limited by the server."
        case .serverError(let code):
            return "Server error with HTTP status \(code)."
        case .clientError(let code):
            return "Client error with HTTP status \(code)."
        case .decodingError(let underlying):
            return "Failed to decode response: \(underlying.localizedDescription)"
        case .invalidResponse:
            return "The server returned an invalid or unexpected response."
        case .transportError(let underlying):
            return "Network transport error: \(underlying.localizedDescription)"
        }
    }
}

// MARK: - NetworkService

/// Lightweight async networking layer built on `URLSession`.
///
/// Centralises HTTP error mapping so callers receive typed `NetworkError`
/// values instead of raw status codes. Conforms to Swift concurrency via
/// `actor` isolation to ensure all internal state mutations are data-race-free.
actor NetworkService {

    // MARK: - Shared Instance

    static let shared = NetworkService()

    // MARK: - Private State

    private let session: URLSession
    private let decoder: JSONDecoder

    // MARK: - Init

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = true
        self.session = URLSession(configuration: config)

        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    // MARK: - Public API

    /// Performs a network request and decodes the response body as `T`.
    ///
    /// - Throws: `NetworkError` for HTTP-level and decoding failures.
    func request<T: Decodable>(_ endpoint: URLRequest) async throws -> T {
        let (data, response) = try await requestData(endpoint)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(underlying: error)
        }
    }

    /// Performs a network request and returns the raw `Data` and validated
    /// `HTTPURLResponse`.
    ///
    /// - Throws: `NetworkError` for all non-2xx status codes and transport failures.
    func requestData(_ endpoint: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let urlResponse: URLResponse

        do {
            (data, urlResponse) = try await session.data(for: endpoint)
        } catch {
            throw NetworkError.transportError(underlying: error)
        }

        guard let httpResponse = urlResponse as? HTTPURLResponse else {
            throw NetworkError.invalidResponse
        }

        try validate(response: httpResponse)

        return (data, httpResponse)
    }

    /// Performs a network request with automatic retry on transient failures,
    /// decoding the response body as `T`.
    ///
    /// - Parameter maxRetries: The number of retry attempts after the initial request. Total attempts = maxRetries + 1.
    /// - SeeAlso: `requestWithRetry(_:maxRetries:)` for retry semantics.
    func requestWithRetry<T: Decodable>(_ endpoint: URLRequest, maxRetries: Int = 3) async throws -> T {
        let (data, _) = try await requestWithRetry(endpoint, maxRetries: maxRetries)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw NetworkError.decodingError(underlying: error)
        }
    }

    /// Performs a network request with automatic retry on transient failures.
    ///
    /// Retries on: HTTP 429 (rate limited) and HTTP 5xx (server errors).
    /// Backoff schedule: 1 s, 2 s, 4 s (max 3 retries by default).
    /// For 429 responses the `Retry-After` header is respected when it
    /// specifies a longer delay than the computed exponential backoff.
    ///
    /// - Parameter maxRetries: The number of retry attempts after the initial request. Total attempts = maxRetries + 1.
    func requestWithRetry(_ endpoint: URLRequest, maxRetries: Int = 3) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        var baseDelay: TimeInterval = 1.0

        while true {
            do {
                return try await requestData(endpoint)
            } catch let error as NetworkError {
                guard attempt < maxRetries else { throw error }

                let shouldRetry: Bool
                let retryDelay: TimeInterval

                switch error {
                case .rateLimited(let retryAfter):
                    shouldRetry = true
                    retryDelay = max(baseDelay, retryAfter ?? baseDelay)
                case .serverError:
                    shouldRetry = true
                    retryDelay = baseDelay
                default:
                    shouldRetry = false
                    retryDelay = 0
                }

                guard shouldRetry else { throw error }

                try await Task.sleep(for: .seconds(retryDelay))
                attempt += 1
                baseDelay *= 2
            }
        }
    }

    // MARK: - Static Helpers

    /// Builds a `URLRequest` pre-populated with the `Authorization: Bearer` header.
    nonisolated static func authenticatedRequest(
        url: URL,
        accessToken: String,
        method: String = "GET",
        body: Data? = nil
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        return request
    }

    // MARK: - Private Helpers

    /// Maps HTTP status codes to typed `NetworkError` values.
    private func validate(response: HTTPURLResponse) throws {
        let status = response.statusCode

        switch status {
        case 200...299:
            return
        case 401:
            throw NetworkError.unauthorized
        case 429:
            let retryAfter = parseRetryAfter(from: response)
            throw NetworkError.rateLimited(retryAfter: retryAfter)
        case 400...499:
            throw NetworkError.clientError(statusCode: status)
        case 500...599:
            throw NetworkError.serverError(statusCode: status)
        default:
            throw NetworkError.invalidResponse
        }
    }

    /// Parses the `Retry-After` header, which may be either a delay in seconds
    /// (integer) or an HTTP-date string.
    private func parseRetryAfter(from response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After") else {
            return nil
        }

        // Numeric seconds format.
        if let seconds = TimeInterval(value) {
            return seconds
        }

        // HTTP-date format (RFC 7231).
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value) {
            return date.timeIntervalSinceNow
        }

        return nil
    }
}
