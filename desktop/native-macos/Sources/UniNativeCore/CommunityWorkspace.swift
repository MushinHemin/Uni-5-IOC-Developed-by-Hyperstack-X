import Foundation

public struct CommunityWorkspace: Decodable {
    public struct Stats: Decodable {
        public let posts: Int
        public let comments: Int
        public let replies: Int
        public let favorites: Int
        public let unreadNotifications: Int
    }
    public struct Post: Decodable {
        public let postId: String?
        public let title: String?
        public let unavailable: Bool?
    }
    public struct Comment: Decodable, Identifiable {
        public let commentId: String
        public var id: String { commentId }
        public let postId: String
        public let postTitle: String
        public let postUnavailable: Bool
        public let content: String
    }
    public let stats: Stats
    public let recentPosts: [Post]
    public let recentComments: [Comment]
    public let recentReplies: [Comment]
    public let recentFavorites: [Post]
}

public struct NoticePreference: Decodable, Identifiable {
    public let key: String
    public var id: String { key }
    public let enabled: Bool
    public let locked: Bool
}

struct NoticePreferences: Decodable { let items: [NoticePreference] }

enum UniJSONAPI {
    enum Route: String {
        case workspace = "api/me/community-workspace"
        case noticePreferences = "api/me/notification-preferences"
    }

    static func load<T: Decodable>(_ route: Route, server: ServerAddress, token: String, body: Data? = nil) async throws -> T {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration, delegate: DirectConnectionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: server.url.appendingPathComponent(route.rawValue))
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (bytes, response) = try await session.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: bytes)
    }
}
