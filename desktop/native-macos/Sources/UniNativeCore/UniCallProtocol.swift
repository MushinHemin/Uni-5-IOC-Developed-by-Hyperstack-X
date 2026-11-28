import Foundation

public enum CallAction: String {
    case start, accept, decline, end, resume, sync, connected, retry, signal
    case iceConfig = "ice-config"
}

public struct CallPeer: Decodable, Equatable {
    public let id: String
    public let displayName: String
    public let avatar: String?

    public init(id: String, displayName: String, avatar: String?) {
        self.id = id
        self.displayName = displayName
        self.avatar = avatar
    }
}

public struct CallSnapshot: Decodable, Equatable {
    public enum Phase: String, Decodable { case ringing, connecting, reconnecting, connected, ended }
    public enum Direction: String, Decodable { case outgoing, incoming }
    public let id: String
    public let revision: Int
    public let state: Phase
    public let round: Int
    public let direction: Direction
    public let peer: CallPeer?
    public let deadline: Double
    public let serverTime: Double
    public let startedAt: Double?
    public let reason: String?
    public let paused: Bool
    public let resumeKey: String?
}

public struct CallICE: Codable, Equatable {
    public let candidate: String
    public let sdpMid: String?
    public let sdpMLineIndex: Int32?
    public let usernameFragment: String?

    public init(candidate: String, sdpMid: String?, sdpMLineIndex: Int32?, usernameFragment: String?) {
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
        self.usernameFragment = usernameFragment
    }

    public var socketValue: [String: Any] {
        var data: [String: Any] = ["candidate": candidate]
        if let sdpMid { data["sdpMid"] = sdpMid }
        if let sdpMLineIndex { data["sdpMLineIndex"] = sdpMLineIndex }
        if let usernameFragment { data["usernameFragment"] = usernameFragment }
        return data
    }
}

public struct CallSignal: Decodable {
    public enum Kind: String, Decodable { case offer, answer, ice }
    public let id: String
    public let round: Int
    public let kind: Kind
    public let sdp: String?
    public let candidate: CallICE?

    private enum CodingKeys: String, CodingKey { case id, round, kind, value }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        round = try values.decode(Int.self, forKey: .round)
        kind = try values.decode(Kind.self, forKey: .kind)
        if kind == .ice {
            sdp = nil
            candidate = try values.decodeIfPresent(CallICE.self, forKey: .value)
        } else {
            candidate = nil
            sdp = try values.decode(String.self, forKey: .value)
        }
    }
}

public struct CallICEConfiguration: Decodable {
    public struct Server: Decodable {
        public let urls: [String]
        public let username: String?
        public let credential: String?
    }

    public let iceServers: [Server]
    public let iceTransportPolicy: String
}

public struct CallReply: Decodable {
    public let ok: Bool
    public let code: String?
    public let error: String?
    public let id: String?
    public let state: CallSnapshot?
    public let config: CallICEConfiguration?
}

public enum CallTransportEvent {
    case authorized(userID: String)
    case disconnected(recoverable: Bool)
    case state(CallSnapshot)
    case signal(CallSignal)
}

public enum CallTransportError: LocalizedError {
    case offline, timeout, invalidResponse
    case rejected(code: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .offline: "通话信令已断开"
        case .timeout: "服务端未确认通话操作"
        case .invalidResponse: "通话服务返回了无效确认"
        case .rejected(_, let message): message
        }
    }
}
