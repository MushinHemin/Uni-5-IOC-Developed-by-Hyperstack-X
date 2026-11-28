import Foundation

public struct ServerAddress: Equatable, Sendable {
    public let url: URL
    public var origin: String { url.absoluteString }

    public enum Invalid: LocalizedError {
        case address
        public var errorDescription: String? {
            "请输入服务器根地址。远端服务器需要 HTTPS，本机可用 http://127.0.0.1:端口。"
        }
    }

    public init(_ input: String) throws {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.percentEncodedHost?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/",
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              scheme == "https" || (scheme == "http" && ["127.0.0.1", "[::1]"].contains(host)) else {
            throw Invalid.address
        }
        parts.scheme = scheme
        parts.percentEncodedHost = host
        parts.path = ""
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        guard let url = parts.url else { throw Invalid.address }
        self.url = url
    }

    public var isLoopback: Bool {
        ["127.0.0.1", "::1", "[::1]"].contains(url.host ?? "")
    }

    var pollingURL: URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.path = "/socket.io/"
        components.queryItems = [URLQueryItem(name: "EIO", value: "4"),
                                 URLQueryItem(name: "transport", value: "polling")]
        return components.url!
    }

    var webSocketURL: URL {
        var parts = URLComponents()
        parts.scheme = url.scheme == "https" ? "wss" : "ws"
        parts.percentEncodedHost = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedHost
        parts.port = url.port
        parts.path = "/socket.io/"
        parts.queryItems = [URLQueryItem(name: "EIO", value: "4"),
                            URLQueryItem(name: "transport", value: "websocket")]
        return parts.url!
    }
}
