import Foundation

/// Never forward a Keychain credential or an API-key query to a redirect target.
private final class RejectProviderRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// `429 Too Many Requests` from a server that also says how long to wait.
public struct HTTPRateLimit: Error, Equatable, Sendable {
    public var retryAfter: Duration

    public init(retryAfter: Duration) {
        self.retryAfter = retryAfter
    }

    /// Reads `Retry-After`, which is a number of seconds or a date. Nil when it says neither.
    init?(header: String?, now: Date = .now) {
        guard let text = header?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if let seconds = Int(text) {
            retryAfter = .seconds(max(0, seconds))
        } else if let date = try? Date(text, strategy: .http) {
            retryAfter = .seconds(max(0, date.timeIntervalSince(now)))
        } else {
            return nil
        }
    }
}

public enum BoundedHTTP {
    /// With `reportsRetryAfter`, a `429` that says how long to wait throws `HTTPRateLimit` instead of `httpError(429)`.
    public static func data(
        for request: URLRequest, limit: Int = 1_048_576, reportsRetryAfter: Bool = false
    ) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = min(15, request.timeoutInterval)
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: RejectProviderRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard (200...299).contains(http.statusCode) else {
                if reportsRetryAfter, http.statusCode == 429,
                   let limit = HTTPRateLimit(header: http.value(forHTTPHeaderField: "Retry-After")) { throw limit }
                throw RemoteServerDiscoveryError.httpError(http.statusCode)
            }
            let cap = min(limit, 2_097_152)
            guard response.expectedContentLength <= cap else { throw URLError(.dataLengthExceedsMaximum) }
            var data = Data()
            for try await byte in stream {
                guard data.count < cap else { throw URLError(.dataLengthExceedsMaximum) }
                data.append(byte)
            }
            return data
        } catch let error as RemoteServerDiscoveryError {
            throw error
        } catch let error as HTTPRateLimit {
            throw error
        } catch {
            try Task.checkCancellation()
            // Discard underlying userInfo, which can include credentials and query tokens.
            throw URLError((error as? URLError)?.code ?? .badServerResponse)
        }
    }
}
