import Foundation

public enum CloudError: Error, LocalizedError {
    case invalidSession, expiredSession, invalidResponse, http(Int), invalidDevice

    public var errorDescription: String? {
        switch self {
        case .invalidSession: "Enter a complete JetKVM Cloud Cookie header, not a Google token."
        case .expiredSession: "Cloud session expired. Sign in on the official website and import a new session."
        case .invalidResponse: "Invalid response from JetKVM Cloud."
        case .http(let code): "JetKVM Cloud returned HTTP \(code)."
        case .invalidDevice: "Invalid cloud device ID."
        }
    }
}

/// Opaque server-issued cookies. Never decode, log or persist outside Keychain.
public struct CloudSession: Sendable {
    public let cookieHeader: String

    public init(cookieHeader: String) throws {
        let value = cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 32_768,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw CloudError.invalidSession
        }
        let pairs = value.split(separator: ";", omittingEmptySubsequences: false)
        guard pairs.allSatisfy({ pair in
            let parts = pair.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty &&
                parts[0].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "!#$%&'*+-.^_`|~".contains($0)) }
        }) else { throw CloudError.invalidSession }
        self.cookieHeader = value
    }
}

public struct CloudDevice: Decodable, Sendable, Identifiable {
    public let id: String
    public let name: String?
    public let online: Bool?
    public let version: String?
}

public struct CloudUser: Decodable, Sendable {
    public let email: String?
    public let sub: String
}

public struct CloudICEServer: Decodable, Sendable {
    public let urls: [String]
    public let username: String?
    public let credential: String?

    private enum CodingKeys: String, CodingKey { case urls, username, credential }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let single = try? c.decode(String.self, forKey: .urls) { urls = [single] }
        else { urls = try c.decode([String].self, forKey: .urls) }
        guard !urls.isEmpty, urls.allSatisfy({ value in
            ["stun:", "stuns:", "turn:", "turns:"].contains(where: { value.hasPrefix($0) })
        }) else { throw CloudError.invalidResponse }
        username = try c.decodeIfPresent(String.self, forKey: .username)
        credential = try c.decodeIfPresent(String.self, forKey: .credential)
    }
}

public struct CloudICEConfiguration: Decodable, Sendable {
    public let iceServers: [CloudICEServer]
    private enum CodingKeys: String, CodingKey { case iceServers }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let single = try? c.decode(CloudICEServer.self, forKey: .iceServers) { iceServers = [single] }
        else { iceServers = try c.decode([CloudICEServer].self, forKey: .iceServers) }
        guard !iceServers.isEmpty else { throw CloudError.invalidResponse }
    }
}

public enum CloudEndpoint {
    public static let baseURL = URL(string: "https://api.jetkvm.com")!
    public static func signaling(deviceID: String) throws -> URL {
        guard !deviceID.isEmpty, deviceID.utf8.count <= 512,
              !deviceID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw CloudError.invalidDevice
        }
        var components = URLComponents(string: "wss://api.jetkvm.com/webrtc/signaling/client")!
        components.queryItems = [URLQueryItem(name: "id", value: deviceID)]
        guard let url = components.url else { throw CloudError.invalidDevice }
        return url
    }
}
