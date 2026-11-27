import Combine
import Foundation

@MainActor
public final class ChatSession: ObservableObject {
    @Published public private(set) var user: UniUser?
    @Published public private(set) var targets: [ChatTarget] = []
    @Published public private(set) var selection: ChatTarget?
    @Published public private(set) var room: UniRoom?
    @Published public private(set) var messages: [UniMessage] = []
    @Published public private(set) var isSigningIn = false
    @Published public private(set) var isOpening = false
    @Published public private(set) var isSending = false
    @Published public private(set) var signInNotice: String?
    @Published public private(set) var chatNotice: String?
    @Published public private(set) var endpoint: ServerAddress?

    public enum SendResult {
        case confirmed, rejected, uncertain
    }

    private struct SignIn {
        let account: String
        let password: String
        let remember: Bool
    }

    private struct Lobby: Decodable {
        let rooms: [UniRoom]
        let users: [UniUser]
        let privateUnread: [String: Int]
    }

    private struct RoomJoined: Decodable {
        let room: UniRoom
        let messages: [UniMessage]
    }

    private struct SendAck: Decodable {
        let ok: Bool
        let messageId: String?
        let error: String?
    }

    private var transport: UniSocket?
    private var deadline: Task<Void, Never>?
    private var signIn: SignIn?
    private var completion: ((SendResult) -> Void)?
    private var acknowledgement = 0
    private var groupRooms: [UniRoom] = []
    private var knownNames: [String: String] = [:]
    private var onlineIDs: Set<String> = []
    private var recentIDs: Set<String> = []
    private let decoder = JSONDecoder()

    public init() {}

    public static func normalizedAccount(_ raw: String) throws -> String {
        let account = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
        guard (1...24).contains(account.utf8.count), account.unicodeScalars.allSatisfy(allowed.contains) else {
            throw AccountError.invalid
        }
        return account
    }

    public enum AccountError: LocalizedError {
        case invalid
        public var errorDescription: String? { "请输入 1–24 位英文、数字或下划线作为账号。" }
    }

    public func logIn(address: String, account: String, password: String, remember: Bool) {
        guard user == nil, !isSigningIn else { return }
        do {
            let server = try ServerAddress(address)
            let normalized = try Self.normalizedAccount(account)
            guard password.utf16.count >= 6 else {
                signInNotice = "密码至少需要 6 位。"
                return
            }
            endpoint = server
            signIn = SignIn(account: normalized, password: password, remember: remember)
            signInNotice = nil
            isSigningIn = true
            let socket = UniSocket(address: server)
            socket.onPacket = { [weak self] in self?.receive($0) }
            socket.onFailure = { [weak self] in self?.disconnect(notice: $0) }
            transport = socket
            socket.start()
            setDeadline(seconds: 18) { $0.disconnect(notice: "登录超时，请重试。") }
        } catch {
            signInNotice = error.localizedDescription
        }
    }

    public func logOut() {
        disconnect(notice: nil)
    }

    public func open(_ target: ChatTarget) {
        guard user != nil, !isOpening, !isSending, targets.contains(where: { $0.id == target.id }) else { return }
        selection = target
        room = nil
        messages = []
        chatNotice = nil
        isOpening = true
        setDeadline(seconds: 15) {
            $0.disconnect(notice: "进入会话超时。请重新登录后再打开会话。")
        }
        transport?.send(target.openEvent, payload: target.serverID)
    }

    public func send(_ text: String, completion: @escaping (SendResult) -> Void) {
        guard user != nil, room != nil, !isOpening, !isSending else { return }
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        guard content.utf16.count <= 1000 else {
            chatNotice = "消息最多 1000 个 UTF-16 代码单元，表情可能占多位。"
            completion(.rejected)
            return
        }
        acknowledgement += 1
        isSending = true
        chatNotice = nil
        self.completion = completion
        setDeadline(seconds: 12) {
            $0.finishSend(.uncertain, notice: "未收到发送确认。请先在会话历史中核对，再决定是否重发。")
        }
        transport?.send("chat message", payload: [
            "content": content,
            "clientMessageId": UUID().uuidString
        ], ack: acknowledgement)
    }

    private func receive(_ packet: SocketPacket) {
        switch packet {
        case .connected:
            if let signIn {
                transport?.send("login", payload: ["account": signIn.account, "password": signIn.password])
            }
        case .event(let name, let arguments):
            receiveEvent(name, payload: arguments.first)
        case .acknowledgement(let id, let arguments):
            guard isSending, id == acknowledgement else { return }
            let reply: SendAck? = decode(arguments.first)
            if let reply, reply.ok, let messageId = reply.messageId, !messageId.isEmpty {
                finishSend(.confirmed)
            } else if let reply, !reply.ok {
                finishSend(.rejected, notice: reply.error ?? "消息发送失败。")
            } else {
                finishSend(.uncertain, notice: "服务端的确认无法识别，请在会话历史中核对。")
            }
        default: break
        }
    }

    private func receiveEvent(_ name: String, payload: Any?) {
        switch name {
        case "authSuccess":
            guard let signIn, let endpoint else { return }
            guard let data = payload as? [String: Any], let identity: UniUser = decode(data["user"]) else {
                disconnect(notice: "服务端未返回有效的账号信息。")
                return
            }
            self.signIn = nil
            deadline?.cancel()
            isSigningIn = false
            user = identity
            if signIn.remember {
                do { try KeychainPasswords.save(signIn.password, server: endpoint, account: signIn.account) }
                catch { chatNotice = "已登录，Mac 钥匙串未能保存密码。" }
            }
            // The existing service sends authenticated lobby data directly after authSuccess.
        case "authError":
            disconnect(notice: payload as? String ?? "需要重新登录。")
        case "loggedOut":
            disconnect(notice: "当前会话已失效，请重新登录。")
        default:
            guard let user else { return }
            receiveChatEvent(name, payload: payload, currentUser: user)
        }
    }

    private func receiveChatEvent(_ name: String, payload: Any?, currentUser: UniUser) {
        switch name {
        case "lobby":
            guard let lobby: Lobby = decode(payload) else { return }
            groupRooms = lobby.rooms
            recentIDs.formUnion(lobby.privateUnread.keys)
            updatePresence(lobby.users, ownID: currentUser.id)
        case "onlineUsers":
            let data = payload as? [String: Any]
            if let users: [UniUser] = decode(data?["users"]) {
                updatePresence(users, ownID: currentUser.id)
            }
        case "private notification":
            let data = payload as? [String: Any]
            guard let sender: UniUser = decode(data?["from"]) else { return }
            knownNames[sender.id] = sender.name
            recentIDs.insert(sender.id)
            rebuildTargets(ownID: currentUser.id)
        case "profile updated":
            let data = payload as? [String: Any]
            if let updated: UniUser = decode(data?["user"]), updated.id == currentUser.id { user = updated }
        case "room joined":
            guard isOpening, let selection else { return }
            guard let joined: RoomJoined = decode(payload), selection.matches(joined.room),
                  joined.messages.allSatisfy({ $0.roomId == joined.room.id }) else {
                disconnect(notice: "服务端返回的会话与当前选择不一致，请重新登录。")
                return
            }
            deadline?.cancel()
            room = joined.room
            messages = joined.messages
            isOpening = false
            if selection.kind == .person {
                recentIDs.insert(selection.serverID)
                rebuildTargets(ownID: currentUser.id)
            }
        case "history":
            if let room, let history: [UniMessage] = decode(payload),
               history.allSatisfy({ $0.roomId == room.id }) { messages = history }
        case "chat message", "message recalled":
            guard let message: UniMessage = decode(payload), message.roomId == room?.id else { return }
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = message
            } else if name == "chat message" {
                messages.append(message)
            }
        case "room deleted":
            let data = payload as? [String: Any]
            if let room, data?["roomId"] as? String == room.id {
                if isSending { finishSend(.uncertain) }
                selection = nil
                self.room = nil
                messages = []
                chatNotice = "此会话已被移除。"
            }
        case "messageError":
            if isOpening {
                deadline?.cancel()
                isOpening = false
                selection = nil
            }
            chatNotice = payload as? String ?? "服务器未能完成操作。"
        default: break
        }
    }

    private func updatePresence(_ people: [UniUser], ownID: String) {
        onlineIDs = Set(people.map(\.id))
        for person in people { knownNames[person.id] = person.name }
        rebuildTargets(ownID: ownID)
    }

    private func rebuildTargets(ownID: String) {
        let groups = groupRooms.map { ChatTarget(kind: .group, serverID: $0.id, title: $0.name, detail: nil) }
        let people = onlineIDs.union(recentIDs).subtracting([ownID]).map { id in
            ChatTarget(kind: .person, serverID: id, title: knownNames[id] ?? "私聊 · " + String(id.prefix(8)),
                       detail: onlineIDs.contains(id) ? "在线" : "离线")
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        targets = groups + people
    }

    private func setDeadline(seconds: Int, action: @escaping (ChatSession) -> Void) {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) }
            catch { return }
            if let self { action(self) }
        }
    }

    private func finishSend(_ result: SendResult, notice: String? = nil) {
        deadline?.cancel()
        isSending = false
        if let notice { chatNotice = notice }
        let callback = completion
        completion = nil
        callback?(result)
    }

    private func disconnect(notice: String?) {
        transport?.stop()
        transport = nil
        deadline?.cancel()
        let outgoing = isSending
        if outgoing { finishSend(.uncertain) }
        signIn = nil
        isSigningIn = false
        isOpening = false
        user = nil
        groupRooms = []
        knownNames = [:]
        onlineIDs = []
        recentIDs = []
        targets = []
        selection = nil
        room = nil
        messages = []
        chatNotice = nil
        if outgoing {
            signInNotice = [notice, "上一条消息未确认。重新登录后请在原会话历史中核对。"]
                .compactMap { $0 }.joined(separator: " ")
        } else {
            signInNotice = notice
        }
    }

    private func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) else {
            return nil
        }
        return try? decoder.decode(T.self, from: data)
    }
}
