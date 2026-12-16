import Foundation

/// Never forward a Keychain credential or an API-key query to a redirect target.
private final class RejectProviderRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public enum BoundedHTTP {
    public static func data(for request: URLRequest, limit: Int = 1_048_576) async throws -> Data {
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
        } catch {
            try Task.checkCancellation()
            // Discard underlying userInfo, which can include credentials and query tokens.
            throw URLError((error as? URLError)?.code ?? .badServerResponse)
        }
    }
}
