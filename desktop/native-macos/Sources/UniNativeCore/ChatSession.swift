import Combine
import Foundation
import UniMessageCore

@MainActor
public final class ChatSession: ObservableObject {
    @Published public private(set) var user: UniUser?
    @Published public private(set) var targets: [ChatTarget] = []
    @Published public private(set) var selection: ChatTarget?
    @Published public private(set) var room: UniRoom?
    @Published public private(set) var messages: [UniMessage] = []
    private var messageIndex = MessageIndex<String>()
    @Published public private(set) var latestLiveMessageID: String?
    @Published public private(set) var isSigningIn = false
    @Published public private(set) var isOpening = false
    @Published public private(set) var isSending = false
    @Published public private(set) var signInNotice: String?
    @Published public private(set) var chatNotice: String?
    @Published public private(set) var endpoint: ServerAddress?
    @Published public private(set) var connectionStatus: ConnectionStatus = .idle
    @Published public private(set) var connectionIssue: ConnectionIssue?
    @Published public private(set) var supportsCalls = false
    private let callEvents = PassthroughSubject<CallTransportEvent, Never>()
    public var callTransport: AnyPublisher<CallTransportEvent, Never> { callEvents.eraseToAnyPublisher() }
    private var callRequests: [Int: (CheckedContinuation<CallReply, Error>, Task<Void, Never>)] = [:]

    @Published public private(set) var people: [UniUser] = []
    @Published public private(set) var notices: [UniNotice] = []
    @Published public private(set) var unreadNotices = 0
    @Published public private(set) var incomingNotice: UniNotice?
    @Published public private(set) var unreadChat = 0
    @Published public private(set) var stickers: StickerCatalog?
    @Published public private(set) var bulletins: [UniBulletin] = []
    @Published public private(set) var forumPosts: [ForumPost] = []
    @Published public private(set) var forumDetail: ForumThread?
    @Published public private(set) var loadedProfile: UniProfile?
    @Published public private(set) var communityNotice: String?
    @Published public private(set) var forumRevision = 0
    @Published public private(set) var canLoadMorePosts = false
    @Published public private(set) var isUpdatingPost = false
    @Published public private(set) var isUploadingPostImage = false
    @Published public private(set) var adminSnapshot: AdminSnapshot?
    @Published public private(set) var adminNotice: String?
    @Published public private(set) var adminBulletinRevision = 0
    @Published public private(set) var isPublishingBulletin = false
    private var adminTimeout: Task<Void, Never>?
    @Published public private(set) var searchResults: SearchResults?
    @Published public private(set) var roomActivity: String?
    @Published public private(set) var typingUsers: [String] = []
    public var typingText: String? {
        guard let first = typingUsers.first else { return nil }
        if typingUsers.count == 1 { return "\(first) 正在输入..." }
        return "\(typingUsers.prefix(2).joined(separator: "、")) 等 \(typingUsers.count) 人正在输入..."
    }
    @Published public private(set) var canLoadOlder = false
    @Published public private(set) var isLoadingOlder = false
    @Published public private(set) var latencyMilliseconds: Int?
    public private(set) var reconnectCount = 0
    @Published public private(set) var workspace: CommunityWorkspace?
    @Published public private(set) var noticePreferences: [NoticePreference] = []
    @Published public private(set) var workspaceNotice: String?
    @Published public private(set) var isUpdatingPreferences = false

    public enum SendResult {
        case confirmed, rejected, uncertain
    }

    private struct SignIn {
        let account: String
        let password: String
        let remember: Bool
        let nickname: String?
    }

    private struct Recovery {
        let server: ServerAddress
        let login: SignIn
        let userID: String?
    }

    private struct Lobby: Decodable {
        let rooms: [UniRoom]
        let users: [UniUser]
        let privateUnread: [String: Int]
        let chatUnreadCount: Int?
    }

    private struct SendAck: Decodable {
        let ok: Bool
        let messageId: String?
        let error: String?
    }

    private struct TypingEvent: Decodable {
        let username: String
        let isTyping: Bool
        let roomId: String
    }

    private struct OutgoingMessage {
        let key = UUID().uuidString
        let event: String
        var payload: [String: String]
        var media: (bytes: Data, mime: String)?
    }

    @Published public private(set) var unconfirmedRoomIDs: Set<String> = []
    private var unconfirmedMessages: [String: OutgoingMessage] = [:]
    private var activeMessage: (roomID: String, message: OutgoingMessage)?
    private var roomDrafts: [String: String] = [:]
    private var typingIdleTask: Task<Void, Never>?

    private var transport: UniSocket?
    private var deadline: Task<Void, Never>?
    private var bearerToken: String?
    private var uploadTask: Task<Void, Never>?
    private var latencyLoop: Task<Void, Never>?
    private var signIn: SignIn?
    private var registrationSubmitted = false
    private var recovery: Recovery?
    private var restoreTarget: ChatTarget?
    private var retryTask: Task<Void, Never>?
    private var diagnosisTask: Task<Void, Never>?
    private var attempt = 0
    private var connectionGeneration = 0
    private var networkAvailable = true
    private var sleeping = false
    private var uncertainSend = false
    private var completion: ((SendResult) -> Void)?
    private var acknowledgement = 0
    private var pendingSendID: Int?
    private var pendingRead: (id: Int, message: UniMessage)?
    private var deferredRead: UniMessage?
    private var receiptTimeout: Task<Void, Never>?
    private var paginationTimeout: Task<Void, Never>?
    private var groupRooms: [UniRoom] = []
    private var knownNames: [String: String] = [:]
    private var onlineIDs: Set<String> = []
    private var recentIDs: Set<String> = []
    private var privateUnread: [String: Int] = [:]
    private var creatingRoom = false
    private var seenMessageID: String?
    private var requestedPost: String?
    private var forumSort = "latest"
    private var forumFilter = "all"
    private var forumLimit = 20
    private var forumPageCache: [String: [ForumPost]] = [:]
    private var postMutation: (event: String, post: String?)?
    private var postMutationTimeout: Task<Void, Never>?
    private var postImageUpload: Task<Void, Never>?
    private var pendingPostImage: (token: String, completion: (String?) -> Void)?
    private var requestedProfile: String?
    private var knownAvatars: [String: String] = [:]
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
        authenticate(address: address, account: account, password: password, remember: remember, nickname: nil)
    }

    public func clearSignInNotice() {
        signInNotice = nil
    }

    public func register(address: String, account: String, password: String, nickname: String, remember: Bool) {
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.utf16.count <= 20 else {
            signInNotice = "昵称最长 20 位。"
            return
        }
        authenticate(address: address, account: account, password: password, remember: remember, nickname: name)
    }

    private func authenticate(address: String, account: String, password: String, remember: Bool, nickname: String?) {
        guard user == nil, !isSigningIn else { return }
        do {
            let server = try ServerAddress(address)
            let normalized = try Self.normalizedAccount(account)
            guard password.utf16.count >= 6 else {
                signInNotice = "密码至少需要 6 位。"
                return
            }
            retryTask?.cancel()
            diagnosisTask?.cancel()
            recovery = nil
            restoreTarget = nil
            uncertainSend = false
            clearConversationDrafts()
            attempt = 0
            let login = SignIn(account: normalized, password: password, remember: remember, nickname: nickname)
            if nickname == nil { recovery = Recovery(server: server, login: login, userID: nil) }
            beginConnection(server: server, login: login)
        } catch {
            signInNotice = error.localizedDescription
        }
    }

    private func beginConnection(server: ServerAddress, login: SignIn) {
        retryTask?.cancel()
        retryTask = nil
        diagnosisTask?.cancel()
        connectionGeneration += 1
        endpoint = server
        if sleeping || (!networkAvailable && !server.isLoopback) {
            connectionStatus = sleeping ? .sleeping : .waitingForNetwork
            let issue = ConnectionIssue(.offline, phase: .upgrade)
            connectionIssue = sleeping ? nil : issue
            signInNotice = sleeping ? "Mac 唤醒后可继续连接。" : issue.detail
            if login.nickname != nil { signInNotice = signInNotice.map { $0 + "注册尚未提交，请稍后手动重试。" } }
            return
        }
        signIn = login
        registrationSubmitted = false
        connectionIssue = nil
        signInNotice = nil
        isSigningIn = true
        connectionStatus = .connecting(.upgrade)
        let socket = UniSocket(address: server)
        socket.onPacket = { [weak self] in self?.receive($0) }
        socket.onPhase = { [weak self] phase in
            self?.connectionStatus = .connecting(phase)
        }
        socket.onFailure = { [weak self, weak socket] issue in
            guard let self, let socket, transport === socket else { return }
            failed(issue)
        }
        transport = socket
        socket.start()
        setDeadline(seconds: 18) {
            $0.failed(ConnectionIssue(.timeout, phase: .authentication))
        }
    }

    private func failed(_ failure: ConnectionIssue) {
        rememberRoom()
        let registering = signIn?.nickname != nil
        let registrationNotice: String? = registering
            ? (registrationSubmitted ? "注册结果未确认。请先用该账号试登录。" : "注册尚未提交，服务恢复后可重试。")
            : nil
        let issue = endpoint.map { ConnectionDiagnostics.contextualize(failure, at: $0) } ?? failure
        let notice = [issue.detail, registrationNotice].compactMap { $0 }.joined(separator: " ")
        disconnect(notice: notice, preservingRecovery: !registering)
        connectionIssue = issue
        if issue.phase == .upgrade && [.http, .timeout, .upgrade, .ended].contains(issue.kind), let endpoint {
            let expected = connectionGeneration
            diagnosisTask = Task { [weak self] in
                let diagnosis = await ConnectionDiagnostics.httpCheck(endpoint)
                guard let self, !Task.isCancelled, expected == connectionGeneration else { return }
                let refined = ConnectionDiagnostics.refineUpgrade(issue, with: diagnosis, at: endpoint)
                connectionIssue = refined
                if let current = signInNotice, current.hasPrefix(issue.detail) {
                    signInNotice = refined.detail + String(current.dropFirst(issue.detail.count))
                }
                scheduleRetry(for: refined)
            }
        } else {
            scheduleRetry(for: issue)
        }
    }

    private func scheduleRetry(for issue: ConnectionIssue) {
        guard recovery != nil, issue.permitsRetry else {
            connectionStatus = .stopped
            return
        }
        if sleeping || (!networkAvailable && endpoint?.isLoopback != true) {
            connectionStatus = sleeping ? .sleeping : .waitingForNetwork
            return
        }
        reconnectCount += 1
        attempt += 1
        let delay = ReconnectSchedule.seconds(attempt: attempt, jitter: Double.random(in: 0.8...1.2))
        connectionStatus = .retrying(attempt, Int(ceil(delay)))
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(Int(delay * 1000))) }
            catch { return }
            self?.resumeIfPossible()
        }
    }

    @discardableResult
    public func reconnectNow() -> Bool {
        guard recovery != nil, !isSigningIn, !isSending else { return false }
        if user != nil {
            rememberRoom()
            disconnect(notice: nil, preservingRecovery: true)
        }
        resumeIfPossible()
        return true
    }

    public func networkChanged(available: Bool, routeChanged: Bool = false) {
        let wasAvailable = networkAvailable
        networkAvailable = available
        guard let endpoint, !endpoint.isLoopback, !sleeping else { return }
        if !available && (user != nil || isSigningIn || recovery != nil) {
            suspendNetwork(sleep: false)
        } else if available && !wasAvailable && connectionStatus == .waitingForNetwork {
            resumeIfPossible()
        } else if available && routeChanged && user != nil {
            suspendNetwork(sleep: false)
            resumeIfPossible()
        }
    }

    public func willSleep() {
        sleeping = true
        if user != nil || isSigningIn || recovery != nil { suspendNetwork(sleep: true) }
    }

    public func didWake() {
        sleeping = false
        if connectionStatus == .sleeping { resumeIfPossible() }
    }

    private func suspendNetwork(sleep: Bool) {
        rememberRoom()
        let registering = signIn?.nickname != nil
        let notice = registering
            ? (registrationSubmitted ? "注册结果未确认。请在网络恢复后先尝试登录。" : "注册尚未提交，请在网络恢复后手动重试。")
            : nil
        disconnect(notice: notice, preservingRecovery: !registering)
        connectionStatus = recovery == nil ? .stopped : (sleep ? .sleeping : .waitingForNetwork)
    }

    private func resumeIfPossible() {
        guard let recovery, transport == nil else { return }
        beginConnection(server: recovery.server, login: recovery.login)
    }

    private func rememberRoom() {
        guard recovery != nil else { return }
        if let selection {
            restoreTarget = selection
        } else if let room {
            restoreTarget = ChatTarget(kind: .group, serverID: room.id, title: room.name,
                                       detail: nil, unread: 0, avatar: nil)
        }
    }

    public func logOut() {
        disconnect(notice: nil)
        connectionStatus = .idle
    }

    public func createGroup(name: String, code: String) {
        guard user != nil, !isOpening, !isSending else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf16.count <= 28 else {
            chatNotice = "请输入不超过 28 位的聊天组名称。"
            return
        }
        chatNotice = nil
        stopTyping()
        selection = nil
        isOpening = true
        creatingRoom = true
        setDeadline(seconds: 15) { $0.disconnect(notice: "服务端未确认创建结果，重新登录后可刷新列表。") }
        emitAuthenticated("create room", payload: ["name": name, "code": code])
    }

    public func refreshStickers() { emitAuthenticated("get stickers") }

    public func sendSticker(_ sticker: UniSticker, completion: @escaping (SendResult) -> Void) {
        submit(OutgoingMessage(event: "chat sticker", payload: ["stickerId": sticker.id]), completion: completion)
    }

    public func markRead(through message: UniMessage) {
        guard message.roomId == room?.id, seenMessageID != message.id else { return }
        if let pendingRead {
            if pendingRead.message.id != message.id { deferredRead = message }
            return
        }
        acknowledgement += 1
        let id = acknowledgement
        pendingRead = (id, message)
        transport?.send("mark room read", payload: ["roomId": message.roomId,
                                                   "cursor": ["id": message.id, "timestamp": message.timestamp]], ack: id)
        receiptTimeout?.cancel()
        receiptTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) }
            catch { return }
            if let self, self.pendingRead?.id == id {
                self.pendingRead = nil
                self.deferredRead = nil
            }
        }
    }

    private func resetHistoryRequests() {
        pendingRead = nil
        deferredRead = nil
        seenMessageID = nil
        receiptTimeout?.cancel()
        paginationTimeout?.cancel()
        isLoadingOlder = false
    }

    public func loadOlder() {
        guard !isLoadingOlder, canLoadOlder, let first = messages.first, first.roomId == room?.id else { return }
        isLoadingOlder = true
        emitAuthenticated("get room history", payload: ["roomId": first.roomId, "limit": 60,
                                                         "before": ["id": first.id, "timestamp": first.timestamp]])
        paginationTimeout?.cancel()
        paginationTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) }
            catch { return }
            guard let self, self.room?.id == first.roomId, self.isLoadingOlder else { return }
            self.isLoadingOlder = false
            self.chatNotice = "较早历史未及时返回，可以重试。"
        }
    }

    public func recall(_ message: UniMessage) {
        guard let user, message.canRecall(by: user.id), message.roomId == room?.id else { return }
        emitAuthenticated("recall message", payload: message.id)
    }

    public func refreshLobby() { emitAuthenticated("get lobby") }

    public func leave() {
        guard !isOpening, !isSending, room != nil else { return }
        resetTyping()
        selection = nil
        room = nil
        replaceMessages([])
        latestLiveMessageID = nil
        chatNotice = nil
        roomActivity = nil
        canLoadOlder = false
        resetHistoryRequests()
        emitAuthenticated("leave room")
    }

    public func refreshForum(sort: String = "latest", filter: String = "all") {
        communityNotice = nil
        if sort != forumSort || filter != forumFilter {
            forumSort = sort
            forumFilter = filter
            forumLimit = 20
            forumPosts = Array((forumPageCache[sort + ":" + filter] ?? []).prefix(forumLimit))
            canLoadMorePosts = false
        }
        requestForumPage()
    }

    public func loadMorePosts() {
        guard canLoadMorePosts, forumLimit < 120 else { return }
        forumLimit = min(120, forumLimit + 20)
        canLoadMorePosts = false
        requestForumPage()
    }

    private func requestForumPage() {
        emitAuthenticated("get forum posts", payload: ["sort": forumSort, "filter": forumFilter, "limit": forumLimit])
    }

    public func openPost(_ id: String) {
        communityNotice = nil
        requestedPost = id
        forumDetail = nil
        emitAuthenticated("get forum post", payload: id)
    }

    public func publishPost(title: String, content: String, html: String = "") {
        savePost(id: nil, title: title, content: content, html: html)
    }

    public func editPost(_ post: ForumPost, title: String, content: String, html: String) {
        guard mayManageForumContribution(authorID: post.userId) else { return }
        savePost(id: post.id, title: title, content: content, html: html)
    }

    public func mayManageForumContribution(authorID: String) -> Bool {
        guard let user else { return false }
        return user.id == authorID || user.isAdmin == true
    }

    public func deletePost(_ post: ForumPost) {
        guard requestedPost == post.id, mayManageForumContribution(authorID: post.userId),
              beginPostMutation(event: "forum post deleted", post: post.id) else { return }
        emitAuthenticated("delete forum post", payload: post.id)
    }

    public func deleteComment(_ comment: ForumComment) {
        guard mayManageForumContribution(authorID: comment.userId), comment.isDeleted != true else { return }
        emitAuthenticated("delete forum comment", payload: comment.id)
    }

    public func toggleCommentLike(_ comment: ForumComment) {
        guard comment.isDeleted != true else { return }
        emitAuthenticated("toggle comment like", payload: comment.id)
    }

    private func savePost(id: String?, title: String, content: String, html: String) {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf16.count <= 80, content.utf16.count <= 3000, html.utf16.count <= 60_000 else {
            communityNotice = "请输入标题和正文。标题最多 80 位，正文最多 3000 位。"
            return
        }
        let event = id == nil ? "forum post created" : "forum post updated"
        guard beginPostMutation(event: event, post: id) else { return }
        var payload = ["title": title, "content": content, "contentHtml": html]
        if let id { payload["postId"] = id }
        emitAuthenticated(id == nil ? "create forum post" : "update forum post", payload: payload)
    }

    private func beginPostMutation(event: String, post: String?) -> Bool {
        guard user != nil, connectionStatus == .connected, !isUpdatingPost, !isUploadingPostImage else { return false }
        communityNotice = nil
        isUpdatingPost = true
        postMutation = (event, post)
        postMutationTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.finishPostMutation()
            self?.communityNotice = "服务端未确认帖子操作。请刷新核对结果。"
        }
        return true
    }

    private func finishPostMutation() {
        postMutationTimeout?.cancel()
        postMutationTimeout = nil
        postMutation = nil
        isUpdatingPost = false
    }

    public func uploadPostImage(_ data: Data, mime: String, completion: @escaping (String?) -> Void) {
        guard let token = bearerToken, let endpoint, connectionStatus == .connected,
              !isUploadingPostImage, !isUpdatingPost, !data.isEmpty, data.count <= Self.maximumImageBytes,
              MediaUpload.imageTypes.contains(mime) else { completion(nil); return }
        communityNotice = nil
        isUploadingPostImage = true
        let draftToken = UUID().uuidString.lowercased()
        pendingPostImage = (draftToken, completion)
        postImageUpload = Task { [weak self] in
            do {
                let ticket = try await MediaUpload.ticket(for: data, mime: mime, event: "upload post image",
                                                          endpoint: endpoint, token: token)
                guard let self, !Task.isCancelled, bearerToken == token else { return }
                emitAuthenticated("upload post image", payload: ["base64": ticket, "draftToken": draftToken])
                try await Task.sleep(for: .seconds(12))
                finishPostImage(nil, notice: "服务端未确认帖子图片，请重新选择图片后再试。")
            } catch {
                guard let self, !Task.isCancelled, bearerToken == token else { return }
                finishPostImage(nil, notice: (error as? MediaUpload.Failure)?.message ?? "帖子图片上传失败。")
            }
        }
    }

    private func finishPostImage(_ path: String?, notice: String? = nil) {
        postImageUpload?.cancel()
        postImageUpload = nil
        let pending = pendingPostImage
        pendingPostImage = nil
        isUploadingPostImage = false
        if let notice { communityNotice = notice }
        pending?.completion(path)
    }

    public func refreshWorkspace() async {
        guard let endpoint, let token = bearerToken else { return }
        workspaceNotice = nil
        do {
            async let summary: CommunityWorkspace = UniJSONAPI.load(.workspace, server: endpoint, token: token)
            async let preferences: NoticePreferences = UniJSONAPI.load(.noticePreferences, server: endpoint, token: token)
            let (workspace, settings) = try await (summary, preferences)
            guard !Task.isCancelled, token == bearerToken else { return }
            self.workspace = workspace
            noticePreferences = settings.items
        } catch {
            if !Task.isCancelled && token == bearerToken { workspaceNotice = "工作台加载失败，请刷新重试。" }
        }
    }

    public func setNoticePreference(_ key: String, enabled: Bool) async {
        guard !isUpdatingPreferences, let endpoint, let token = bearerToken,
              noticePreferences.contains(where: { $0.key == key && !$0.locked }) else { return }
        isUpdatingPreferences = true
        workspaceNotice = nil
        defer { if token == bearerToken { isUpdatingPreferences = false } }
        do {
            let payload = try JSONSerialization.data(withJSONObject: ["key": key, "enabled": enabled])
            let settings: NoticePreferences = try await UniJSONAPI.load(.noticePreferences, server: endpoint,
                                                                        token: token, body: payload)
            if token == bearerToken { noticePreferences = settings.items }
        } catch {
            if token == bearerToken { workspaceNotice = "通知偏好未获确认，刷新后可核对。" }
        }
    }

    public func toggleFavorite(_ post: String) { emitAuthenticated("toggle post favorite", payload: post) }
    public func toggleLike(_ post: String) { emitAuthenticated("toggle post like", payload: post) }

    public func comment(on post: String, content: String, parent: String? = nil) {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, content.utf16.count <= 1000 else { return }
        communityNotice = nil
        emitAuthenticated("create forum comment", payload: ["postId": post, "content": content, "parentCommentId": parent ?? ""])
    }

    public func openProfile(_ id: String) {
        communityNotice = nil
        requestedProfile = id
        loadedProfile = nil
        emitAuthenticated("get user profile", payload: id)
    }

    public func privateTarget(for profile: UniProfile) -> ChatTarget? {
        guard let user, profile.id != user.id else { return nil }
        knownNames[profile.id] = profile.name
        knownAvatars[profile.id] = profile.avatar
        recentIDs.insert(profile.id)
        rebuildTargets(ownID: user.id)
        return targets.first { $0.kind == .person && $0.serverID == profile.id }
    }

    public func saveBio(_ text: String) {
        guard text.utf16.count <= 200 else { communityNotice = "个人简介最多 200 位。"; return }
        communityNotice = nil
        emitAuthenticated("update profile details", payload: ["bio": text])
    }

    public func star(_ id: String) { emitAuthenticated("star user", payload: id) }
    public func refreshNotifications() { emitAuthenticated("get notifications", payload: ["limit": 80]) }
    public func markNotificationRead(_ id: String) { emitAuthenticated("mark notification read", payload: id) }
    public func markAllNotificationsRead() { emitAuthenticated("mark all notifications read") }
    public func refreshBulletins() { emitAuthenticated("get bulletins") }
    public func readBulletin(_ id: String) { emitAuthenticated("mark bulletin read", payload: id) }
    public func refreshAdmin() {
        guard user?.isAdmin == true else { return }
        emitAuthenticated("admin get dashboard")
    }

    public func publishAdminBulletin(title: String, content: String) {
        guard user?.isAdmin == true, connectionStatus == .connected, !isPublishingBulletin else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !content.isEmpty, title.utf16.count <= 90, content.utf16.count <= 1200 else {
            adminNotice = "公告标题限 90 个字符，正文限 1200 个字符，均为必填。"
            return
        }
        isPublishingBulletin = true
        adminNotice = nil
        emitAuthenticated("admin publish bulletin", payload: [
            "title": title, "content": content, "priority": "normal", "type": "admin"
        ])
        adminTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.finishAdminPublication("服务端未确认发布。请到公告信箱核对后再试。")
        }
    }

    private func finishAdminPublication(_ result: String?) {
        adminTimeout?.cancel()
        adminTimeout = nil
        isPublishingBulletin = false
        adminNotice = result
    }

    public func search(_ query: String) {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, keyword.utf16.count <= 120 else { searchResults = nil; return }
        emitAuthenticated("search", payload: ["q": keyword, "scope": "all", "limit": 20])
    }

    private func emitAuthenticated(_ event: String, payload: Any? = nil) {
        if user != nil { transport?.send(event, payload: payload) }
    }

    public func open(_ target: ChatTarget) {
        guard user != nil, !isOpening, !isSending, targets.contains(where: { $0.id == target.id }) else { return }
        resetTyping()
        selection = target
        roomActivity = nil
        canLoadOlder = false
        resetHistoryRequests()
        room = nil
        replaceMessages([])
        latestLiveMessageID = nil
        chatNotice = nil
        isOpening = true
        setDeadline(seconds: 15) {
            $0.disconnect(notice: "进入会话超时。请重新登录后再打开会话。")
        }
        transport?.send(target.openEvent, payload: target.serverID)
    }

    public func send(_ text: String, completion: @escaping (SendResult) -> Void) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        guard content.utf16.count <= 1000 else {
            chatNotice = "消息最多 1000 个 UTF-16 代码单元，表情可能占多位。"
            completion(.rejected)
            return
        }
        submit(OutgoingMessage(event: "chat message", payload: ["content": content]), completion: completion)
    }

    public static let maximumImageBytes = MediaUpload.maximumImageBytes
    public static let maximumVoiceBytes = MediaUpload.maximumVoiceBytes

    public func sendImage(_ data: Data, mime: String, completion: @escaping (SendResult) -> Void) {
        guard !data.isEmpty, data.count <= Self.maximumImageBytes, MediaUpload.imageTypes.contains(mime) else {
            chatNotice = "可发送不超过 5 MB 的 JPG、PNG、GIF 或 WebP 图片。"
            completion(.rejected)
            return
        }
        submit(OutgoingMessage(event: "chat image", payload: [:], media: (data, mime)), completion: completion)
    }

    public func sendVoice(_ data: Data, duration: Int, completion: @escaping (SendResult) -> Void) {
        guard !data.isEmpty, data.count <= Self.maximumVoiceBytes, (1...120).contains(duration) else {
            chatNotice = "语音须为 1–120 秒，且不能超过 3 MB。"
            completion(.rejected)
            return
        }
        submit(OutgoingMessage(event: "chat voice", payload: ["duration": String(duration)], media: (data, "audio/mp4")),
               completion: completion)
    }

    public func draft(in roomID: String) -> String { roomDrafts[roomID] ?? "" }

    public func setDraft(_ text: String, in roomID: String) {
        roomDrafts[roomID] = text.isEmpty ? nil : String(text.prefix(4_000))
    }

    public func updateTyping(for text: String) {
        guard user != nil, room != nil, connectionStatus == .connected, !isOpening else { return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            stopTyping()
            return
        }
        typingIdleTask?.cancel()
        transport?.send("typing", payload: true)
        typingIdleTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1_800)) }
            catch { return }
            self?.stopTyping()
        }
    }

    private func stopTyping() {
        guard let typingIdleTask else { return }
        typingIdleTask.cancel()
        self.typingIdleTask = nil
        if room != nil { transport?.send("typing", payload: false) }
    }

    private func resetTyping() {
        stopTyping()
        if !typingUsers.isEmpty { typingUsers.removeAll() }
    }

    public func retryUnconfirmed(completion: @escaping (SendResult) -> Void) {
        guard let room, let message = unconfirmedMessages[room.id] else { return }
        submit(message, completion: completion)
    }

    public func discardUnconfirmed() {
        guard let room, !isSending else { return }
        unconfirmedMessages[room.id] = nil
        unconfirmedRoomIDs.remove(room.id)
        chatNotice = nil
    }

    private func clearConversationDrafts() {
        roomDrafts.removeAll()
        unconfirmedMessages.removeAll()
        unconfirmedRoomIDs.removeAll()
    }

    private func submit(_ message: OutgoingMessage, completion: @escaping (SendResult) -> Void) {
        guard user != nil, let room, let endpoint, connectionStatus == .connected, !isOpening, !isSending else {
            completion(.rejected)
            return
        }
        if let preceding = unconfirmedMessages[room.id], preceding.key != message.key {
            chatNotice = "请先处理当前会话中待确认的消息。"
            completion(.rejected)
            return
        }
        if unconfirmedMessages[room.id] == nil, unconfirmedMessages.count >= 8 {
            chatNotice = "请先处理其他会话中待确认的消息。"
            completion(.rejected)
            return
        }
        if message.media != nil && bearerToken == nil {
            chatNotice = "服务端未提供上传凭据，请重新登录后发送附件。"
            completion(.rejected)
            return
        }
        stopTyping()
        isSending = true
        chatNotice = nil
        self.completion = completion
        activeMessage = (room.id, message)
        guard let media = message.media, let token = bearerToken else {
            sendForConfirmation(message, payload: message.payload)
            return
        }
        uploadTask = Task { [weak self] in
            do {
                let ticket = try await MediaUpload.ticket(for: media.bytes, mime: media.mime, event: message.event,
                                                          endpoint: endpoint, token: token)
                guard let self, !Task.isCancelled, bearerToken == token, self.room?.id == room.id else { return }
                var payload = message.payload
                payload["base64"] = ticket
                sendForConfirmation(message, payload: payload)
            } catch {
                guard let self, !Task.isCancelled, bearerToken == token else { return }
                let notice = (error as? MediaUpload.Failure)?.message ?? "媒体上传失败，请检查网络后重试。"
                finishSend(.rejected, notice: notice)
            }
        }
    }

    public static let reactions = ["👍", "❤️", "😂", "😭", "⭐", "🎉"]

    public func react(_ reaction: String, to message: UniMessage) {
        guard Self.reactions.contains(reaction), room?.id == message.roomId, message.recalled != true else { return }
        emitAuthenticated("message reaction", payload: ["messageId": message.id, "reaction": reaction])
    }

    private func sendForConfirmation(_ message: OutgoingMessage, payload: [String: String]) {
        acknowledgement += 1
        var payload = payload
        payload["clientMessageId"] = message.key
        setDeadline(seconds: 12) {
            $0.finishSend(.uncertain, notice: "未收到发送确认，可使用原发送编号重试。")
        }
        pendingSendID = acknowledgement
        transport?.send(message.event, payload: payload, ack: acknowledgement)
    }

    public func requestCall(_ action: CallAction, payload: [String: Any]) async throws -> CallReply {
        guard supportsCalls, user != nil, let transport, callRequests.count < 128 else {
            throw CallTransportError.offline
        }
        acknowledgement += 1
        let requestID = acknowledgement
        return try await withCheckedThrowingContinuation { continuation in
            let timeout = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(4_500)) } catch { return }
                self?.completeCallRequest(requestID, with: .failure(CallTransportError.timeout))
            }
            callRequests[requestID] = (continuation, timeout)
            transport.send("uni-call:" + action.rawValue, payload: payload, ack: requestID)
        }
    }

    private func completeCallRequest(_ id: Int, with result: Result<CallReply, Error>) {
        guard let (continuation, timeout) = callRequests.removeValue(forKey: id) else { return }
        timeout.cancel()
        continuation.resume(with: result)
    }

    private func receive(_ packet: SocketPacket) {
        switch packet {
        case .connected:
            if let signIn {
                var payload = ["account": signIn.account, "password": signIn.password]
                if let nickname = signIn.nickname {
                    payload["username"] = nickname
                    registrationSubmitted = true
                }
                connectionStatus = .connecting(.authentication)
                transport?.send(signIn.nickname == nil ? "login" : "register", payload: payload)
            }
        case .chat(let event):
            if let user { receiveMessage(event, currentUser: user) }
        case .event(let name, let arguments):
            receiveEvent(name, payload: arguments.first)
        case .acknowledgement(let id, let arguments):
            if callRequests[id] != nil {
                if let reply: CallReply = decode(arguments.first) {
                    if reply.ok { completeCallRequest(id, with: .success(reply)) }
                    else {
                        completeCallRequest(id, with: .failure(CallTransportError.rejected(code: reply.code ?? "unknown",
                                                                                           message: reply.error ?? "通话操作失败")))
                    }
                } else { completeCallRequest(id, with: .failure(CallTransportError.invalidResponse)) }
                return
            }
            if let read = pendingRead, id == read.id {
                receiptTimeout?.cancel()
                pendingRead = nil
                if (arguments.first as? [String: Any])?["ok"] as? Bool == true, room?.id == read.message.roomId {
                    seenMessageID = read.message.id
                }
                let next = deferredRead
                deferredRead = nil
                if let next { markRead(through: next) }
                return
            }
            guard isSending, id == pendingSendID else { return }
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
            let restoring = recovery?.userID != nil
            if let expected = recovery?.userID, expected != identity.id {
                disconnect(notice: "该账号的服务端身份已发生变化。请手动登录以确认。")
                return
            }
            self.signIn = nil
            deadline?.cancel()
            isSigningIn = false
            attempt = 0
            connectionIssue = nil
            connectionStatus = .connected
            bearerToken = data["apiToken"] as? String
            recovery = Recovery(server: endpoint,
                                login: SignIn(account: signIn.account, password: signIn.password, remember: false, nickname: nil),
                                userID: identity.id)
            user = identity
            supportsCalls = (data["features"] as? [String: Bool])?["uniCall"] == true
            if supportsCalls { callEvents.send(.authorized(userID: identity.id)) }
            measureLatency()
            latencyLoop = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(10)) }
                    catch { return }
                    self?.measureLatency()
                }
            }
            if signIn.remember && !restoring {
                do { try KeychainPasswords.save(signIn.password, server: endpoint, account: signIn.account) }
                catch { chatNotice = "已登录，Mac 钥匙串未能保存密码。" }
            }
            // The existing service sends authenticated lobby data directly after authSuccess.
        case "authError":
            disconnect(notice: payload as? String ?? "需要重新登录。")
        case "loggedOut":
            disconnect(notice: "当前会话已失效，请重新登录。")
        case "uni-call:state":
            if supportsCalls, let snapshot: CallSnapshot = decode(payload) { callEvents.send(.state(snapshot)) }
        case "uni-call:signal":
            if supportsCalls, let signal: CallSignal = decode(payload) { callEvents.send(.signal(signal)) }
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
            privateUnread = lobby.privateUnread
            if let count = lobby.chatUnreadCount { unreadChat = count }
            recentIDs.formUnion(lobby.privateUnread.keys)
            updatePresence(lobby.users, ownID: currentUser.id)
            if let target = restoreTarget {
                restoreTarget = nil
                if target.kind == .person {
                    knownNames[target.serverID] = target.title
                    recentIDs.insert(target.serverID)
                    rebuildTargets(ownID: currentUser.id)
                }
                open(target)
            }
        case "onlineUsers":
            let data = payload as? [String: Any]
            if let users: [UniUser] = decode(data?["users"]) {
                updatePresence(users, ownID: currentUser.id)
            }
        case "private notification":
            let data = payload as? [String: Any]
            guard let sender: UniUser = decode(data?["from"]) else { return }
            knownNames[sender.id] = sender.name
            knownAvatars[sender.id] = sender.avatar
            recentIDs.insert(sender.id)
            rebuildTargets(ownID: currentUser.id)
        case "profile updated":
            let data = payload as? [String: Any]
            if let updated: UniUser = decode(data?["user"]), updated.id == currentUser.id { user = updated }
        case "room joined":
            if let joined: RoomJoined = decode(payload) {
                receiveMessage(.joined(joined), currentUser: currentUser)
            } else if isOpening {
                disconnect(notice: "服务端返回了无效的会话。")
            }
        case "history":
            if let history: [UniMessage] = decode(payload) { receiveMessage(.history(history), currentUser: currentUser) }
        case "room history":
            if let page: RoomHistoryPage = decode(payload) { receiveMessage(.page(page), currentUser: currentUser) }
        case "chat message", "message recalled":
            if let message: UniMessage = decode(payload) {
                receiveMessage(.message(message, recalled: name == "message recalled"), currentUser: currentUser)
            }
        case "typing":
            guard let event: TypingEvent = decode(payload), event.roomId == room?.id,
                  !event.username.isEmpty, event.username != currentUser.name else { return }
            if let index = typingUsers.firstIndex(of: event.username) {
                if !event.isTyping { typingUsers.remove(at: index) }
            } else if event.isTyping {
                typingUsers.append(event.username)
            }
        case "system":
            guard let room, dataValue("roomId", in: payload) as? String == room.id,
                  let name = dataValue("username", in: payload) as? String,
                  let type = dataValue("type", in: payload) as? String else { return }
            if type == "join" { roomActivity = "\(name) 加入了 \(room.name)" }
            if type == "leave" { roomActivity = "\(name) 离开了 \(room.name)" }
        case "reaction:update":
            guard let id = dataValue("messageId", in: payload) as? String,
                  let index = messageIndex.position(of: id),
                  let reactions: [UniReaction] = decode(dataValue("reactions", in: payload)) else { return }
            messages[index].reactions = reactions
        case "room deleted":
            let data = payload as? [String: Any]
            if let room, data?["roomId"] as? String == room.id {
                if isSending { finishSend(.uncertain) }
                resetTyping()
                selection = nil
                self.room = nil
                replaceMessages([])
                chatNotice = "此会话已被移除。"
            }
        case "messageError":
            isLoadingOlder = false
            if isOpening {
                deadline?.cancel()
                isOpening = false
                creatingRoom = false
                selection = nil
            }
            chatNotice = payload as? String ?? "服务器未能完成操作。"
        default: receiveSupplement(name, payload)
        }
    }

    public func hasLoadedMessage(_ id: String) -> Bool { messageIndex.position(of: id) != nil }

    private func replaceMessages(_ messages: [UniMessage]) {
        messageIndex.reset(capacity: messages.count)
        self.messages = messages.filter { messageIndex.append($0.id) }
    }

    private func receiveMessage(_ event: ChatWireEvent, currentUser: UniUser) {
        switch event {
        case .joined(let joined):
            guard isOpening else { return }
            guard creatingRoom ? joined.room.type == "group" : selection?.matches(joined.room) == true,
                  joined.messages.allSatisfy({ $0.roomId == joined.room.id }) else {
                disconnect(notice: "服务端返回的会话与当前选择不一致，请重新登录。")
                return
            }
            deadline?.cancel()
            resetTyping()
            room = joined.room
            replaceMessages(joined.messages)
            if uncertainSend {
                chatNotice = "上次发送未得到确认，可在原会话使用原发送编号重试。"
                uncertainSend = false
            }
            canLoadOlder = joined.messages.count >= 300
            isOpening = false
            creatingRoom = false
            if let selection, selection.kind == .person {
                recentIDs.insert(selection.serverID)
                rebuildTargets(ownID: currentUser.id)
            }
        case .history(let history):
            if let room, history.allSatisfy({ $0.roomId == room.id }) { replaceMessages(history) }
        case .page(let page):
            guard isLoadingOlder, page.roomId == room?.id else { return }
            isLoadingOlder = false
            paginationTimeout?.cancel()
            canLoadOlder = page.hasMore
            let eligible = page.messages.filter { $0.roomId == page.roomId }
            let indices = messageIndex.prepend(eligible.map(\.id))
            if !indices.isEmpty { messages = indices.map { eligible[$0] } + messages }
        case .message(let message, let recalled):
            guard message.roomId == room?.id else { return }
            if let index = messageIndex.position(of: message.id) {
                messages[index] = message
            } else if !recalled, messageIndex.append(message.id) {
                let name = message.displayName ?? message.username
                if let index = typingUsers.firstIndex(of: name) { typingUsers.remove(at: index) }
                latestLiveMessageID = message.id
                messages.append(message)
            }
        }
    }

    private func receiveSupplement(_ name: String, _ payload: Any?) {
        let data = payload as? [String: Any]
        switch name {
        case "latency:pong":
            if let sent = payload as? Double {
                let elapsed = ProcessInfo.processInfo.systemUptime - sent
                if (0...60).contains(elapsed) { latencyMilliseconds = Int((elapsed * 1000).rounded()) }
            }
        case "forum posts":
            guard let sort = data?["sort"] as? String, let filter = data?["filter"] as? String,
                  let posts: [ForumPost] = decode(data?["posts"]) else { return }
            forumPageCache[sort + ":" + filter] = posts
            guard sort == forumSort, filter == forumFilter else { return }
            forumPosts = Array(posts.prefix(forumLimit))
            canLoadMorePosts = posts.count >= forumLimit && forumLimit < 120
        case "post image uploaded":
            guard let image = data?["image"] as? [String: Any],
                  let pendingPostImage, image["draftToken"] as? String == pendingPostImage.token,
                  let path = image["url"] as? String else { return }
            finishPostImage(path)
        case "forum post deleted":
            guard let id = data?["postId"] as? String else { return }
            if requestedPost == id {
                requestedPost = nil
                forumDetail = nil
            }
            if postMutation?.event == name, postMutation?.post == id { finishPostMutation() }
        case "forum post detail", "forum post updated", "forum post created":
            guard let thread: ForumThread = decode(payload) else { return }
            if name == "forum post created" {
                requestedPost = thread.post.id
                emitAuthenticated("get forum post", payload: thread.post.id)
            }
            if thread.post.id == requestedPost { forumDetail = thread }
            if let mutation = postMutation, mutation.event == name, mutation.post == nil || mutation.post == thread.post.id {
                finishPostMutation()
                forumRevision += 1
            }
        case "user profile":
            if let profile: UniProfile = decode(data?["profile"]), profile.id == requestedProfile {
                loadedProfile = profile
            }
        case "notifications":
            if let items: [UniNotice] = decode(data?["items"]) { notices = items }
            if let count = data?["unreadCount"] as? Int { unreadNotices = count }
        case "notification:new", "notification:read":
            if let item: UniNotice = decode(payload) {
                notices.removeAll { $0.id == item.id }
                notices.insert(item, at: 0)
                if name == "notification:new" && !item.read { incomingNotice = item }
            }
        case "unread:update":
            if let count = data?["notificationUnread"] as? Int { unreadNotices = count }
            if let count = data?["chatUnread"] as? Int { unreadChat = count }
        case "stickers":
            stickers = decode(payload)
        case "sticker error":
            chatNotice = payload as? String
        case "bulletins":
            if let items: [UniBulletin] = decode(data?["items"] ?? data?["announcements"]) { bulletins = items }
        case "bulletins updated":
            refreshBulletins()
        case "search results":
            searchResults = decode(payload)
        case "admin dashboard":
            if user?.isAdmin == true { adminSnapshot = decode(payload) }
        case "admin notice":
            guard user?.isAdmin == true else { return }
            let notice = payload as? String
            if isPublishingBulletin && notice == "公告已发布" {
                finishAdminPublication(notice)
                adminBulletinRevision += 1
                refreshBulletins()
            } else { adminNotice = notice }
        case "admin error":
            guard user?.isAdmin == true else { return }
            finishAdminPublication(payload as? String ?? "管理员操作未通过。")
        case "forum error":
            if isUpdatingPost { finishPostMutation() }
            if isUploadingPostImage { finishPostImage(nil) }
            communityNotice = payload as? String
        case "profileError", "profileNotice":
            communityNotice = payload as? String
        default: break
        }
    }

    private func updatePresence(_ people: [UniUser], ownID: String) {
        onlineIDs = Set(people.map(\.id))
        self.people = people
        for person in people {
            knownNames[person.id] = person.name
            knownAvatars[person.id] = person.avatar
        }
        rebuildTargets(ownID: ownID)
    }

    private func rebuildTargets(ownID: String) {
        let groups = groupRooms.map { room in
            ChatTarget(kind: .group, serverID: room.id, title: room.name,
                       detail: "加入 \(room.joinedCount ?? 0) 人 · 在线 \(room.onlineCount ?? 0) 人",
                       unread: room.unreadCount ?? 0, avatar: nil)
        }
        let people = onlineIDs.union(recentIDs).subtracting([ownID]).map { id in
            ChatTarget(kind: .person, serverID: id, title: knownNames[id] ?? "私聊 · " + String(id.prefix(8)),
                       detail: onlineIDs.contains(id) ? "在线" : "离线", unread: privateUnread[id] ?? 0, avatar: knownAvatars[id])
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        targets = groups + people
    }

    private func measureLatency() {
        emitAuthenticated("latency:ping", payload: ProcessInfo.processInfo.systemUptime)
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
        uploadTask?.cancel()
        uploadTask = nil
        pendingSendID = nil
        if let active = activeMessage {
            switch result {
            case .confirmed:
                unconfirmedMessages[active.roomID] = nil
                unconfirmedRoomIDs.remove(active.roomID)
            case .uncertain:
                unconfirmedMessages[active.roomID] = active.message
                unconfirmedRoomIDs.insert(active.roomID)
            case .rejected:
                break
            }
        }
        activeMessage = nil
        isSending = false
        if let notice { chatNotice = notice }
        let callback = completion
        completion = nil
        callback?(result)
    }

    private func disconnect(notice: String?, preservingRecovery: Bool = false) {
        connectionGeneration += 1
        resetTyping()
        supportsCalls = false
        callEvents.send(.disconnected(recoverable: preservingRecovery))
        for id in Array(callRequests.keys) { completeCallRequest(id, with: .failure(CallTransportError.offline)) }
        retryTask?.cancel()
        retryTask = nil
        diagnosisTask?.cancel()
        diagnosisTask = nil
        if !preservingRecovery {
            recovery = nil
            restoreTarget = nil
            uncertainSend = false
            connectionIssue = nil
            attempt = 0
        }
        connectionStatus = .stopped
        transport?.stop()
        transport = nil
        deadline?.cancel()
        latencyLoop?.cancel()
        latencyLoop = nil
        latencyMilliseconds = nil
        bearerToken = nil
        let outgoing = isSending
        if outgoing {
            if preservingRecovery { uncertainSend = true }
            finishSend(.uncertain)
        }
        if !preservingRecovery { clearConversationDrafts() }
        signIn = nil
        registrationSubmitted = false
        isSigningIn = false
        isOpening = false
        user = nil
        groupRooms = []
        people = []
        notices = []
        unreadNotices = 0
        incomingNotice = nil
        unreadChat = 0
        stickers = nil
        bulletins = []
        forumPosts = []
        forumPageCache = [:]
        forumSort = "latest"
        forumFilter = "all"
        forumLimit = 20
        canLoadMorePosts = false
        finishPostMutation()
        finishPostImage(nil)
        forumDetail = nil
        loadedProfile = nil
        communityNotice = nil
        adminSnapshot = nil
        finishAdminPublication(nil)
        searchResults = nil
        workspace = nil
        noticePreferences = []
        workspaceNotice = nil
        isUpdatingPreferences = false
        requestedPost = nil
        requestedProfile = nil
        privateUnread = [:]
        creatingRoom = false
        roomActivity = nil
        canLoadOlder = false
        resetHistoryRequests()
        knownAvatars = [:]
        knownNames = [:]
        onlineIDs = []
        recentIDs = []
        targets = []
        selection = nil
        room = nil
        replaceMessages([])
        latestLiveMessageID = nil
        chatNotice = nil
        if outgoing {
            signInNotice = [notice, "上一条消息未确认。重新登录后请在原会话历史中核对。"]
                .compactMap { $0 }.joined(separator: " ")
        } else {
            signInNotice = notice
        }
    }

    private func dataValue(_ key: String, in payload: Any?) -> Any? {
        (payload as? [String: Any])?[key]
    }

    private func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) else {
            return nil
        }
        return try? decoder.decode(T.self, from: data)
    }
}
