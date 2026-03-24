import Foundation

// MARK: - NetworkError

/// Typed errors produced by `NetworkService` for non-2xx HTTP responses.
enum NetworkError: LocalizedError {
    case unauthorized                       // 401
    case rateLimited(retryAfter: TimeInterval?) // 429
    case clientError(Int)                   // 4xx (excluding 401, 429)
    case serverError(Int)                   // 5xx
    case transportError(underlying: Error)  // URLSession-level failures

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "HTTP 401: Unauthorized"
        case .rateLimited(let after):
            if let after { return "HTTP 429: Rate limited, retry after \(Int(after))s" }
            return "HTTP 429: Rate limited"
        case .clientError(let code):
            return "HTTP \(code): Client error"
        case .serverError(let code):
            return "HTTP \(code): Server error"
        case .transportError(let underlying):
            return "Transport error: \(underlying.localizedDescription)"
        }
    }
}

// MARK: - NetworkService

/// Shared HTTP client used by calendar API clients.
///
/// - `requestData(_:)` — single attempt; throws `NetworkError` on non-2xx.
/// - `requestWithRetry(_:maxAttempts:)` — retries on 429 / 5xx with
///   exponential backoff + jitter; honours `Retry-After` when present.
final class NetworkService: Sendable {

    static let shared = NetworkService()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Single-attempt request

    /// Performs a single HTTP request and validates the response.
    ///
    /// - Throws: `NetworkError` for any non-2xx status code, or
    ///   `NetworkError.transportError` for URLSession failures.
    func requestData(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NetworkError.transportError(underlying: error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw NetworkError.transportError(
                underlying: NSError(
                    domain: "NetworkService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Non-HTTP response received"]
                )
            )
        }
        try validate(statusCode: http.statusCode, response: http, data: data)
        return (data, http)
    }

    // MARK: - Retry request

    /// Performs an HTTP request, retrying on transient errors (429, 5xx).
    ///
    /// Retries use exponential backoff with jitter. On HTTP 429 the
    /// `Retry-After` header is respected when present, and is used as the
    /// delay floor rather than the computed backoff value.
    ///
    /// - Parameters:
    ///   - request: The request to execute.
    ///   - maxAttempts: Total attempts including the first (default 3).
    /// - Throws: `NetworkError` after all attempts are exhausted, or
    ///   immediately for non-retryable errors (4xx other than 429).
    func requestWithRetry(
        _ request: URLRequest,
        maxAttempts: Int = 3
    ) async throws -> (Data, HTTPURLResponse) {
        var baseDelay: Double = 1.0
        var lastError: Error = NetworkError.transportError(
            underlying: NSError(domain: "NetworkService", code: -1)
        )

        for attempt in 1...maxAttempts {
            do {
                return try await requestData(request)
            } catch NetworkError.rateLimited(let retryAfter) {
                lastError = NetworkError.rateLimited(retryAfter: retryAfter)
                if attempt == maxAttempts { break }
                // Use Retry-After when present, otherwise use backoff.
                let delay = retryAfter ?? baseDelay * (1.0 + Double.random(in: 0..<1.0))
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                baseDelay *= 2
            } catch NetworkError.serverError(let code) {
                lastError = NetworkError.serverError(code)
                if attempt == maxAttempts { break }
                let delay = baseDelay * (1.0 + Double.random(in: 0..<1.0))
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                baseDelay *= 2
            } catch {
                // Non-retryable (4xx, transport errors, etc.) — throw immediately.
                throw error
            }
        }
        throw lastError
    }

    // MARK: - Request Builder

    /// Builds a URL request pre-configured with a Bearer token and optional
    /// JSON body. Defaults to GET when `body` is nil, POST otherwise.
    static func authenticatedRequest(
        url: URL,
        accessToken: String,
        method: String? = nil,
        body: Data? = nil
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpMethod = method ?? "POST"
        } else {
            request.httpMethod = method ?? "GET"
        }
        return request
    }

    // MARK: - Private

    private func validate(statusCode: Int, response: HTTPURLResponse, data: Data) throws {
        switch statusCode {
        case 200...299:
            return
        case 401:
            throw NetworkError.unauthorized
        case 429:
            let retryAfter = retryAfterValue(from: response)
            throw NetworkError.rateLimited(retryAfter: retryAfter)
        case 400...499:
            throw NetworkError.clientError(statusCode)
        case 500...599:
            throw NetworkError.serverError(statusCode)
        default:
            throw NetworkError.clientError(statusCode)
        }
    }

    private func retryAfterValue(from response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After") else { return nil }
        if let seconds = Double(value) { return seconds }
        // RFC 7231 HTTP-date format.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value) {
            let interval = date.timeIntervalSinceNow
            return interval > 0 ? interval : nil
        }
        return nil
    }
}
