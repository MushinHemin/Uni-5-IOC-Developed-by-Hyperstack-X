import Foundation

struct RoomJoined: Decodable, Sendable {
    let room: UniRoom
    let messages: [UniMessage]
}

struct RoomHistoryPage: Decodable, Sendable {
    let roomId: String
    let hasMore: Bool
    let messages: [UniMessage]
}

enum ChatWireEvent: Sendable {
    case joined(RoomJoined)
    case history([UniMessage])
    case page(RoomHistoryPage)
    case message(UniMessage, recalled: Bool)

    static func handles(_ frame: String) -> Bool {
        frame.hasPrefix("42[\"room joined\",") || frame.hasPrefix("42[\"room history\",") ||
        frame.hasPrefix("42[\"history\",") || frame.hasPrefix("42[\"chat message\",") ||
        frame.hasPrefix("42[\"message recalled\",")
    }
}

actor ChatWireDecoder {
    private let decoder = JSONDecoder()

    func decode(_ frame: String) throws -> ChatWireEvent {
        try Task.checkCancellation()
        return try decoder.decode(Envelope.self, from: Data(frame.dropFirst(2).utf8)).event
    }

    private struct Envelope: Decodable {
        let event: ChatWireEvent

        init(from decoder: Decoder) throws {
            var fields = try decoder.unkeyedContainer()
            switch try fields.decode(String.self) {
            case "room joined": event = .joined(try fields.decode(RoomJoined.self))
            case "room history": event = .page(try fields.decode(RoomHistoryPage.self))
            case "history": event = .history(try fields.decode([UniMessage].self))
            case "chat message": event = .message(try fields.decode(UniMessage.self), recalled: false)
            case "message recalled": event = .message(try fields.decode(UniMessage.self), recalled: true)
            default: throw WireError.malformed
            }
        }
    }
}
