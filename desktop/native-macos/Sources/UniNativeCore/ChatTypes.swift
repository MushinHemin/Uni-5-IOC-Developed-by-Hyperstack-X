import Foundation

public struct UniUser: Decodable, Identifiable, Equatable {
    public let id: String
    public let username: String
    public let displayName: String?
    public let avatar: String?
    public let bio: String?
    public let starCount: Int?
    public let isAdmin: Bool?
    public var name: String { displayName ?? username }
}

public struct UniRoom: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let type: String
    public let joinedCount: Int?
    public let onlineCount: Int?
    public let unreadCount: Int?
    public let targetUserId: String?
}

public struct UniMessage: Decodable, Identifiable, Sendable {
    public let id: String
    public let roomId: String
    public let userId: String
    public let username: String
    public let displayName: String?
    public let timestamp: String
    public let avatar: String?
    let type: String
    let content: String?
    public let recalled: Bool?
    public let duration: Int?
    public var reactions: [UniReaction]?

    public var stickerPath: String? { type == "sticker" && recalled != true ? content : nil }

    public var imageContent: String? {
        type == "image" && recalled != true ? content : nil
    }

    public var voiceContent: String? {
        type == "voice" && recalled != true ? content : nil
    }

    public var readAloudText: String? {
        guard type == "text", recalled != true, let content else { return nil }
        let quoteHeader = #"^> 引用 [^:]{1,40}: [^\n]{1,160}\n\n"#
        let body = content.range(of: quoteHeader, options: .regularExpression)
            .map { String(content[$0.upperBound...]) } ?? content
        return body.isEmpty ? nil : body
    }

    public func canRecall(by authorID: String, at now: Date = .now) -> Bool {
        guard userId == authorID, recalled != true, type != "call", type != "recalled" else { return false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fractional = formatter.date(from: timestamp)
        formatter.formatOptions = [.withInternetDateTime]
        guard let sent = fractional ?? formatter.date(from: timestamp) else { return false }
        return now.timeIntervalSince(sent) <= 120
    }

    public var text: String {
        if recalled == true || type == "recalled" { return "消息已撤回" }
        switch type {
        case "text": return content ?? ""
        case "image": return "图片消息"
        case "voice": return "语音消息"
        case "sticker": return "表情消息"
        case "call":
            switch content {
            case "completed":
                let time = duration ?? 0
                return String(format: "语音通话 · %02d:%02d", time / 60, time % 60)
            case "declined": return "语音通话被拒绝"
            case "missed": return "语音通话未接听"
            case "canceled": return "语音通话已取消"
            case "busy": return "对方正在通话"
            case "offline": return "对方离线"
            case "failed": return "语音通话连接失败"
            default: return "语音通话"
            }
        default: return "此版本暂无法显示这条消息"
        }
    }
}

public struct UniReaction: Decodable, Identifiable, Sendable {
    public var id: String { reaction }
    public let reaction: String
    public let count: Int
    public let mine: Bool
}

public struct ChatTarget: Identifiable, Equatable {
    public enum Kind: String { case group, person }
    public let kind: Kind
    public let serverID: String
    public let title: String
    public let detail: String?
    public let unread: Int
    public let avatar: String?
    public var id: String { kind.rawValue + ":" + serverID }

    var openEvent: String { kind == .group ? "join room" : "open private chat" }

    func matches(_ room: UniRoom) -> Bool {
        switch kind {
        case .group: room.type == "group" && room.id == serverID
        case .person: room.type == "private" && room.targetUserId == serverID
        }
    }
}

public struct ForumPost: Decodable, Identifiable {
    public let postId: String
    public var id: String { postId }
    public let userId: String
    public let username: String
    public let avatar: String?
    public let title: String
    public let contentText: String
    public let contentHtml: String?
    public let commentCount: Int
    public let likeCount: Int?
    public let favoriteCount: Int?
    public let likedByMe: Bool?
    public let favoritedByMe: Bool?
    public let createdAt: String
}

public struct ForumComment: Decodable, Identifiable {
    public let commentId: String
    public var id: String { commentId }
    public let userId: String
    public let username: String
    public let avatar: String?
    public let content: String
    public let floorLabel: String
    public let parentCommentId: String?
    public let isDeleted: Bool?
    public let likeCount: Int?
    public let likedByMe: Bool?
    public let createdAt: String
}

public struct ForumThread: Decodable {
    public let post: ForumPost
    public let comments: [ForumComment]
}

public struct UniProfile: Decodable, Identifiable {
    public let id: String
    public let username: String
    public let displayName: String?
    public var name: String { displayName ?? username }
    public let avatar: String?
    public let bio: String
    public let profileBanner: String?
    public let isSelf: Bool
    public let starredToday: Bool
    public let starCount: Int
}

public struct UniNotice: Decodable, Identifiable {
    public let id: String
    public let type: String
    public let title: String
    public let body: String
    public let createdAt: String
    public let read: Bool
    public let targetType: String?
    public let targetId: String?

    enum CodingKeys: String, CodingKey {
        case id, type, title, body, createdAt, targetType, targetId
        case read = "isRead"
    }
}

public struct UniBulletin: Decodable, Identifiable {
    public let id: String
    public let title: String
    public let content: String
    public let read: Bool
    public let createdAt: String
    public let createdBy: String?
}

public struct AdminSnapshot: Decodable {
    public struct Account: Decodable, Identifiable {
        public let id: String
        public let username: String
        public let displayName: String?
        public let online: Bool
        public let isBanned: Bool
    }
    public let users: [Account]
    public let rooms: [UniRoom]
    public let messageCount: Int
    public let onlineCount: Int
}

public struct SearchResults: Decodable {
    public struct Item: Decodable, Identifiable {
        public var id: String { type + ":" + sourceID }
        public let sourceID: String
        public let type: String
        public let title: String
        public let summary: String
        public let targetType: String
        public let targetId: String

        enum CodingKeys: String, CodingKey {
            case sourceID = "id"
            case type, title, summary, targetType, targetId
        }
    }
    public let query: String
    public let results: [Item]
}

public struct StickerCatalog: Decodable {
    public let official: [UniSticker]
    public let personal: [UniSticker]
}

public struct UniSticker: Decodable, Identifiable {
    public let id: String
    public let url: String
    public let title: String
}
