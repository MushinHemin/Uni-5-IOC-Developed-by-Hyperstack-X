import Foundation

public struct UniUser: Decodable, Identifiable, Equatable {
    public let id: String
    public let username: String
    public let displayName: String?
    public var name: String { displayName ?? username }
}

public struct UniRoom: Decodable, Identifiable {
    public let id: String
    public let name: String
    let type: String
    let targetUserId: String?
}

public struct UniMessage: Decodable, Identifiable {
    public let id: String
    public let roomId: String
    public let userId: String
    public let username: String
    public let displayName: String?
    public let timestamp: String
    let type: String
    let content: String?
    let recalled: Bool?

    public var text: String {
        if recalled == true || type == "recalled" { return "消息已撤回" }
        switch type {
        case "text": return content ?? ""
        case "image": return "图片消息"
        case "voice": return "语音消息"
        case "sticker": return "表情消息"
        case "call": return "通话记录"
        default: return "此版本暂无法显示这条消息"
        }
    }
}

public struct ChatTarget: Identifiable, Equatable {
    public enum Kind: String { case group, person }
    public let kind: Kind
    public let serverID: String
    public let title: String
    public let detail: String?
    public var id: String { kind.rawValue + ":" + serverID }

    var openEvent: String { kind == .group ? "join room" : "open private chat" }

    func matches(_ room: UniRoom) -> Bool {
        switch kind {
        case .group: room.type == "group" && room.id == serverID
        case .person: room.type == "private" && room.targetUserId == serverID
        }
    }
}
