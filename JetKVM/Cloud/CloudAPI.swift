import Foundation

/// Fixed official origin; redirects are rejected so session cookies cannot leak to another host.
public final class CloudAPI: NSObject, URLSessionTaskDelegate, Sendable {
    public override init() { super.init() }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? { nil }

    public func user(session: CloudSession) async throws -> CloudUser {
        try await request(path: "me", session: session)
    }

    public func devices(session: CloudSession) async throws -> [CloudDevice] {
        struct Envelope: Decodable { let devices: [CloudDevice] }
        let response: Envelope = try await request(path: "devices", session: session)
        return response.devices
    }

    public func iceConfiguration(session: CloudSession) async throws -> CloudICEConfiguration {
        try await request(path: "webrtc/ice_config", method: "POST", session: session)
    }

    private func request<T: Decodable>(path: String, method: String = "GET", session: CloudSession) async throws -> T {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        let transport = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { transport.invalidateAndCancel() }
        var request = URLRequest(url: CloudEndpoint.baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue(session.cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
        }
        let (data, response) = try await transport.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CloudError.invalidResponse }
        if response.statusCode == 401 { throw CloudError.expiredSession }
        guard (200..<300).contains(response.statusCode) else { throw CloudError.http(response.statusCode) }
        guard data.count <= 2_000_000 else { throw CloudError.invalidResponse }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
