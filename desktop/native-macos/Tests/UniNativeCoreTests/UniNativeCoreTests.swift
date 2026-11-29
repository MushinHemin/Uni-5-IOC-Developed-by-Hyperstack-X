import AVFoundation
import Foundation
import Testing
import UniNativeEditor
@testable import UniNativeCore

struct UniNativeCoreTests {
    @Test
    func testClassicUnlockRequiresFiveContinuousTapsAtMinimum() {
        var lock = ClassicUnlock()
        let clock = ContinuousClock.now
        for offset in 0..<6 { lock.registerTap(slider: 0.5, now: clock + .milliseconds(offset * 100)) }
        #expect(!lock.revealed)
        for offset in 0..<4 { lock.registerTap(slider: 0, now: clock + .milliseconds(offset * 100)) }
        lock.registerTap(slider: 0, now: clock + .seconds(4))
        #expect(!lock.revealed)
        for offset in 1...4 { lock.registerTap(slider: 0, now: clock + .seconds(4) + .milliseconds(offset * 100)) }
        #expect(lock.revealed)
        lock.reset()
        #expect(!lock.revealed)
    }

    @Test
    func testEndpointsAreCanonicalAndPlaintextStaysOnLoopback() throws {
        let server = try ServerAddress(" HTTPS://Uni.Example.COM:443/ ")
        #expect(server.origin == "https://uni.example.com")
        #expect(server.webSocketURL.absoluteString == "wss://uni.example.com/socket.io/?EIO=4&transport=websocket")
        #expect(try ServerAddress("http://127.0.0.1:49152").webSocketURL.host == "127.0.0.1")
        #expect(try ServerAddress("http://[::1]:49152").webSocketURL.scheme == "ws")
        for address in ["http://example.com", "http://127.0.0.1.evil.test", "http://localhost",
                        "https://example.com/base", "https://example.com/?a=b", "https://example.com/#part",
                        "https://name:secret@example.com", "https://example.com:65536", "uni.example.com"] {
            #expect(throws: ServerAddress.Invalid.self) { try ServerAddress(address) }
        }
    }

    @Test
    func testEngineHandshakeHeartbeatAndSocketEventParsing() throws {
        let open = try SocketWire.decode("0{\"sid\":\"test\",\"pingInterval\":25000,\"pingTimeout\":20000}")
        guard case .open(let interval) = open else { Issue.record("Open packet required"); return }
        #expect(interval == 45000)
        guard case .ping = try SocketWire.decode("2") else { Issue.record("Ping packet required"); return }
        guard case .connected = try SocketWire.decode("40{\"sid\":\"test\"}") else { Issue.record("Connect packet required"); return }
        guard case .event(let name, let fields) = try SocketWire.decode(SocketWire.event("chat message", payload: "你好👋", ack: 16)) else {
            Issue.record("Event packet required")
            return
        }
        #expect(name == "chat message")
        #expect(fields.first as? String == "你好👋")
        guard case .acknowledgement(let id, let result) = try SocketWire.decode("4316[{\"ok\":true}]") else {
            Issue.record("Acknowledgement packet required")
            return
        }
        #expect(id == 16)
        #expect((result.first as? [String: Bool])?["ok"] == true)
        #expect(throws: WireError.self) { try SocketWire.decode("43[]") }
    }

    @Test @MainActor
    func testEditorProducesWebMarkupAndRejectsUnsafeResources() throws {
        let document = UniEditorMarkup.importMarkdown("""
        # 中文标题 🌊
        > 一段 **加粗** 和 `代码`
        1. 第一项
        2. [下一项](https://example.org/doc)
        """)
        let html = UniEditorMarkup.encode(document)
        #expect(html.contains("<h2>中文标题 🌊</h2>"))
        #expect(html.contains("<blockquote>"))
        #expect(html.contains("<strong>加粗</strong>"))
        #expect(html.contains("<code>代码</code>"))
        #expect(html.contains("<ol><li>第一项</li><li>"))
        #expect(html.contains("href=\"https://example.org/doc\""))
        let restored = try #require(UniEditorMarkup.native(html))
        #expect(restored.string == document.string)
        #expect(UniEditorMarkup.encode(restored) == html)
        #expect(UniEditorMarkup.safeLink("javascript:alert(1)") == nil)
        #expect(UniEditorMarkup.safeLink("https://user@example.org") == nil)
        #expect(UniEditorMarkup.native("<script>bad()</script>") == nil)
        #expect(UniEditorMarkup.native("<!DOCTYPE body SYSTEM 'file:///tmp/private'><p>text</p>") == nil)
        let assets = try #require(UniEditorMarkup.native("<p>测试<img src=\"/uploads/post-images/post_123.png\"><img src=\"https://example.org/a.png\"></p>"))
        #expect(UniEditorMarkup.imagePaths(in: assets) == ["/uploads/post-images/post_123.png"])
        #expect(UniEditorMarkup.encode(assets).contains("post_123.png"))
        #expect(!UniEditorMarkup.encode(assets).contains("example.org"))
    }

    @Test
    func testReadAloudUsesOnlyTextBody() throws {
        func decodeMessage(type: String, content: String, recalled: Bool = false) throws -> UniMessage {
            let data = try JSONSerialization.data(withJSONObject: [
                "id": "sample", "roomId": "room", "userId": "peer", "username": "Alpha", "timestamp": "",
                "type": type, "content": content, "recalled": recalled
            ])
            return try JSONDecoder().decode(UniMessage.self, from: data)
        }
        let quoted = "> 引用 Alpha: 上一条\n\n读这段 🗨️"
        #expect(try decodeMessage(type: "text", content: quoted).readAloudText == "读这段 🗨️")
        #expect(try decodeMessage(type: "text", content: "普通文本").readAloudText == "普通文本")
        #expect(try decodeMessage(type: "text", content: "> 引用 残缺").readAloudText == "> 引用 残缺")
        #expect(try decodeMessage(type: "text", content: "", recalled: false).readAloudText == nil)
        #expect(try decodeMessage(type: "text", content: quoted, recalled: true).readAloudText == nil)
        for type in ["image", "voice", "sticker", "recalled", "call"] {
            #expect(try decodeMessage(type: type, content: "不可朗读").readAloudText == nil)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"] != nil))
    @MainActor
    func testTypingFollowsCurrentRoomAndComposerLifecycle() async throws {
        let address = try #require(ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"])
        let endpoint = try ServerAddress(address)
        try #require(endpoint.url.host == "127.0.0.1" && endpoint.url.scheme == "http")
        let a = ChatSession()
        let b = ChatSession()
        defer { a.logOut(); b.logOut() }
        a.register(address: address, account: "typing_a", password: "Typing-Fixture-Password", nickname: "Typing A", remember: false)
        b.register(address: address, account: "typing_b", password: "Typing-Fixture-Password", nickname: "Typing B", remember: false)
        try await eventually("registered isolated typing peers") {
            a.targets.contains { $0.serverID == b.user?.id } && b.targets.contains { $0.serverID == a.user?.id }
        }
        a.open(try #require(a.targets.first { $0.serverID == "club-91" }))
        b.open(try #require(b.targets.first { $0.serverID == "club-91" }))
        try await eventually("both peers are in the group") { a.room?.id == "club-91" && b.room?.id == "club-91" }

        a.updateTyping(for: "正在编辑")
        try await eventually("peer typing delivered") { b.typingText == "Typing A 正在输入..." }
        #expect(a.typingText == nil)
        a.updateTyping(for: " \n")
        try await eventually("empty composer clears peer typing") { b.typingText == nil }
        a.updateTyping(for: "暂不发送")
        try await eventually("new editing resumes the indicator") { b.typingText != nil }
        try await eventually("idle timeout clears peer typing") { b.typingText == nil }

        a.updateTyping(for: "准备发送")
        try await eventually("typing before send") { b.typingText != nil }
        var confirmed = false
        a.send("Convergence typing send") { if case .confirmed = $0 { confirmed = true } }
        try await eventually("confirmed send clears peer typing") {
            confirmed && b.messages.last?.text == "Convergence typing send" && b.typingText == nil
        }

        a.updateTyping(for: "准备切换到私聊")
        try await eventually("typing before room switch") { b.typingText != nil }
        a.open(try #require(a.targets.first { $0.serverID == b.user?.id }))
        try await eventually("switch removes the group indicator") {
            a.room?.id.hasPrefix("dm:") == true && b.typingText == nil
        }
        b.open(try #require(b.targets.first { $0.serverID == a.user?.id }))
        try await eventually("both peers in their private thread") { a.room?.id != nil && a.room?.id == b.room?.id }
        b.updateTyping(for: "私聊正在输入")
        try await eventually("typing is visible in the private thread") { a.typingText == "Typing B 正在输入..." }
        b.leave()
        try await eventually("leaving clears typing") { a.typingText == nil && b.typingText == nil }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"] != nil))
    @MainActor
    func testLiveLoginGroupsPrivateMessagesAndHistory() async throws {
        guard let address = ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"],
              let url = try? ServerAddress(address), url.url.host == "127.0.0.1",
              url.url.scheme == "http" else {
            Issue.record("A loopback fixture URI is required")
            return
        }

        let alpha = ChatSession()
        let beta = ChatSession()
        let password = "Local-Fixture-Password"
        defer { alpha.logOut(); beta.logOut() }

        alpha.logIn(address: address, account: "native_alpha", password: "Incorrect-Password", remember: false)
        try await eventually("rejection from real server") { alpha.signInNotice == "账号或密码不对" }
        #expect(alpha.user == nil)
        #expect(alpha.targets.isEmpty)

        alpha.logIn(address: address, account: "NATIVE_ALPHA", password: password, remember: false)
        beta.logIn(address: address, account: "native_beta", password: password, remember: false)
        try await eventually("authenticated presence and room list") {
            alpha.user?.name == "Alpha Native" && beta.user?.name == "Beta Native" &&
                alpha.targets.contains { $0.serverID == beta.user?.id } && beta.targets.contains { $0.serverID == "club-91" }
        }
        let alphaGroup = try #require(alpha.targets.first { $0.serverID == "club-91" })
        let betaGroup = try #require(beta.targets.first { $0.serverID == "club-91" })
        alpha.open(alphaGroup)
        beta.open(betaGroup)
        try await eventually("joining the existing group with history") {
            alpha.room?.id == "club-91" && beta.room?.id == "club-91"
        }

        let groupText = "真原生 · 群聊 👋 " + UUID().uuidString
        var groupConfirmed = false
        alpha.send(groupText) { if case .confirmed = $0 { groupConfirmed = true } }
        try await eventually("database ACK and live delivery in both clients") {
            groupConfirmed && alpha.messages.last?.text == groupText && beta.messages.last?.text == groupText
        }
        let messageID = try #require(alpha.messages.last?.id)
        #expect(beta.messages.last?.id == messageID)

        beta.react("👍", to: try #require(beta.messages.last))
        try await eventually("two clients receive the authoritative reaction") {
            beta.messages.last?.reactions?.first?.mine == true &&
                alpha.messages.last?.reactions?.first?.count == 1
        }
        alpha.recall(try #require(alpha.messages.last))
        try await eventually("author recall reaches both clients") {
            alpha.messages.last?.recalled == true && beta.messages.last?.recalled == true &&
                beta.messages.last?.id == messageID
        }
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP438DwHwAGgAJ/EEwb4QAAAABJRU5ErkJggg=="
        let photo = try #require(Data(base64Encoded: base64))
        var imageConfirmed = false
        beta.sendImage(photo, mime: "image/png") { if case .confirmed = $0 { imageConfirmed = true } }
        try await eventually("native HTTP ticket and realtime image delivery") {
            imageConfirmed && alpha.messages.last?.imageContent == "data:image/png;base64," + base64
        }

        let sample = try #require(ProcessInfo.processInfo.environment["UNI_TEST_VOICE"])
        let clip = try Data(contentsOf: URL(fileURLWithPath: sample))
        var voiceConfirmed = false
        beta.sendVoice(clip, duration: 1) { if case .confirmed = $0 { voiceConfirmed = true } }
        try await eventually("native voice upload, database ACK and live delivery") {
            voiceConfirmed && alpha.messages.contains { $0.voiceContent?.hasPrefix("data:audio/mp4;") == true }
        }
        let received = try #require(alpha.messages.first { $0.voiceContent != nil })
        let encoded = try #require(received.voiceContent?.split(separator: ",", maxSplits: 1).last)
        let returned = try #require(Data(base64Encoded: String(encoded)))
        #expect(returned == clip)
        #expect(received.duration == 1)
        #expect(try AVAudioPlayer(data: returned).duration > 0.9)

        let betaUser = try #require(alpha.targets.first { $0.serverID == beta.user?.id })
        alpha.open(betaUser)
        try await eventually("opening private thread") { alpha.room?.id.hasPrefix("dm:") == true }
        let dmText = "真原生 · 私聊 " + UUID().uuidString
        var dmConfirmed = false
        alpha.send(dmText) { if case .confirmed = $0 { dmConfirmed = true } }
        try await eventually("private message ACK") { dmConfirmed && alpha.messages.last?.text == dmText }
        #expect(!beta.messages.contains { $0.text == dmText })
        beta.open(try #require(beta.targets.first { $0.serverID == alpha.user?.id }))
        try await eventually("private history is visible to the recipient") {
            beta.room?.id == alpha.room?.id && beta.messages.last?.text == dmText
        }
        var replyConfirmed = false
        let reply = "收到 " + UUID().uuidString
        beta.send(reply) { if case .confirmed = $0 { replyConfirmed = true } }
        try await eventually("live return message in the private thread") {
            replyConfirmed && alpha.messages.last?.text == reply
        }

        alpha.logOut()
        #expect(alpha.user == nil)
        #expect(alpha.messages.isEmpty)
        alpha.logIn(address: address, account: "native_alpha", password: password, remember: false)
        try await eventually("fresh login and lobby") { alpha.targets.contains { $0.id == alphaGroup.id } }
        alpha.open(try #require(alpha.targets.first { $0.id == alphaGroup.id }))
        try await eventually("persisted history after fresh login") {
            alpha.room?.id == "club-91" && alpha.messages.contains { $0.id == messageID }
        }
        #expect(alpha.messages.filter { $0.id == messageID }.count == 1)
        #expect(!alpha.messages.contains { $0.text == dmText })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"] != nil))
    @MainActor
    func testNativeRegistrationForumProfileAndNotifications() async throws {
        let address = try #require(ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"])
        let endpoint = try ServerAddress(address)
        guard endpoint.url.host == "127.0.0.1", endpoint.url.scheme == "http" else {
            Issue.record("A loopback fixture URI is required")
            return
        }
        let author = ChatSession()
        let reader = ChatSession()
        defer { author.logOut(); reader.logOut() }
        let account = "napa_" + String(UUID().uuidString.prefix(8)).lowercased()
        author.register(address: address, account: account, password: "Local-Fixture-Password",
                        nickname: "Napa 审计", remember: false)
        reader.logIn(address: address, account: "native_beta", password: "Local-Fixture-Password", remember: false)
        try await eventually("registration, login and latency") {
            author.user?.name == "Napa 审计" && author.latencyMilliseconds != nil && reader.user != nil
        }

        let headline = "隔离验证 " + UUID().uuidString
        author.publishPost(title: headline, content: "原生编辑器写入。", html: "<p><strong>原生编辑器写入。</strong></p>")
        try await eventually("confirmed publication") { author.forumDetail?.post.title == headline }
        let post = try #require(author.forumDetail?.post)
        #expect(post.contentHtml?.contains("<strong>") == true)
        reader.refreshForum()
        try await eventually("forum list reflects published post") { reader.forumPosts.contains { $0.id == post.id } }
        reader.openPost(post.id)
        try await eventually("post detail") { reader.forumDetail?.post.id == post.id }
        reader.comment(on: post.id, content: "测试实时评论")
        try await eventually("comment reflected in post detail") {
            reader.forumDetail?.comments.contains { $0.content == "测试实时评论" } == true
        }
        author.refreshNotifications()
        try await eventually("author receives real comment notification") {
            author.notices.contains { $0.targetId == post.id && !$0.read }
        }
        let notice = try #require(author.notices.first { $0.targetId == post.id && !$0.read })
        author.markNotificationRead(notice.id)
        try await eventually("server confirms read flag") {
            author.notices.first { $0.id == notice.id }?.read == true
        }
        let authorID = try #require(author.user?.id)
        author.saveBio("隔离验收简介")
        try await eventually("bio update") { author.user?.bio == "隔离验收简介" }
        reader.openProfile(authorID)
        try await eventually("profile read-back") { reader.loadedProfile?.bio == "隔离验收简介" }
        await author.refreshWorkspace()
        #expect(author.workspace?.recentPosts.contains { $0.postId == post.id } == true)
        let preference = try #require(author.noticePreferences.first { $0.key == "forum_comment" })
        await author.setNoticePreference(preference.key, enabled: false)
        await author.refreshWorkspace()
        #expect(author.noticePreferences.first { $0.key == preference.key }?.enabled == false)
        reader.search(headline)
        try await eventually("query hits existing post") {
            reader.searchResults?.results.contains { $0.targetId == post.id } == true
        }

        let comment = try #require(reader.forumDetail?.comments.first)
        reader.toggleCommentLike(comment)
        try await eventually("confirmed comment like") { reader.forumDetail?.comments.first?.likedByMe == true }
        reader.deleteComment(comment)
        try await eventually("comment deletion received over Socket.IO") {
            !reader.forumDetail!.comments.contains { $0.id == comment.id && $0.isDeleted != true }
        }

        let bytes = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP438DwHwAGgAJ/EEwb4QAAAABJRU5ErkJggg=="))
        var uploadedPath: String?
        author.uploadPostImage(bytes, mime: "image/png") { uploadedPath = $0 }
        try await eventually("HTTP upload and scoped Socket.IO image confirmation") { uploadedPath != nil }
        let path = try #require(uploadedPath)
        #expect(UniEditorMarkup.isImagePath(path))
        #expect(await ServerAsset.image(path, from: endpoint) == bytes)
        #expect(!reader.mayManageForumContribution(authorID: post.userId))
        reader.editPost(post, title: "拒绝未授权编辑", content: "原文仍保留", html: "<p>原文仍保留</p>")
        let updated = headline + " 已编辑"
        author.editPost(post, title: updated, content: "新正文", html: "<h2>新正文</h2><p><img src=\"\(path)\"></p>")
        try await eventually("author update and subscribed reader receive server copy") {
            author.forumDetail?.post.title == updated && reader.forumDetail?.post.title == updated
        }
        #expect(reader.forumDetail?.post.contentHtml?.contains(path) == true)
        author.deletePost(post)
        try await eventually("authoritative deletion reaches both views") {
            author.forumDetail == nil && reader.forumDetail == nil &&
                !reader.forumPosts.contains { $0.id == post.id }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"] != nil))
    @MainActor
    func testAdminBulletinAuthoritativeRoleAndAttribution() async throws {
        let address = try #require(ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"])
        try #require(ServerAddress(address).isLoopback)
        let admin = ChatSession()
        let member = ChatSession()
        defer { admin.logOut(); member.logOut() }
        admin.logIn(address: address, account: "fixture_admin", password: "Local-Fixture-Admin-Password", remember: false)
        member.logIn(address: address, account: "native_beta", password: "Local-Fixture-Password", remember: false)
        try await eventually("admin and member authenticated") { admin.user?.isAdmin == true && member.user != nil }
        let invalidTitle = "Rejected " + UUID().uuidString
        member.publishAdminBulletin(title: invalidTitle, content: "Member write is rejected")
        #expect(!member.isPublishingBulletin)
        let title = "隔离公告 " + UUID().uuidString
        admin.publishAdminBulletin(title: title, content: "Native 管理验证")
        try await eventually("authoritative publication visible to a separate session") {
            admin.adminBulletinRevision != 0 && member.bulletins.contains { $0.title == title }
        }
        let stored = try #require(member.bulletins.first { $0.title == title })
        #expect(stored.createdBy == admin.user?.id)
        #expect(!member.bulletins.contains { $0.title == invalidTitle })
    }

    @Test
    func testRetryBackoffAndFailureClassification() {
        #expect((1...8).map { ReconnectSchedule.seconds(attempt: $0, jitter: 1) } == [1, 2, 4, 8, 16, 32, 60, 60])
        #expect(ReconnectSchedule.seconds(attempt: 2, jitter: 1.1) == 2.2)
        #expect(ConnectionIssue.network(URLError(.cannotFindHost), phase: .upgrade).kind == .dns)
        let trust = ConnectionIssue.network(URLError(.serverCertificateUntrusted), phase: .upgrade)
        #expect(trust.kind == .tls)
        #expect(!trust.permitsRetry)
        #expect(ConnectionIssue.network(URLError(.cannotConnectToHost), phase: .upgrade).kind == .unreachable)
    }

    @Test
    func testLoginDiagnosticSeparatesLocalPortTunnelAndUpgrade() throws {
        let local = try ServerAddress("http://127.0.0.1:3200")
        let publicServer = try ServerAddress("https://uni.example")
        let refused = ConnectionIssue.network(URLError(.cannotConnectToHost), phase: .upgrade)
        let localIssue = ConnectionDiagnostics.contextualize(refused, at: local)
        #expect(localIssue.kind == .localUnavailable)
        #expect(localIssue.detail.contains("启动本机 Uni Express"))
        #expect(ConnectionDiagnostics.contextualize(refused, at: publicServer).kind == .unreachable)

        let upgrade = ConnectionIssue(.http, phase: .upgrade, code: "HTTP 404")
        let offline = ConnectionIssue(.tunnel, phase: .http, code: "ERR_NGROK_3200")
        let tunnel = ConnectionDiagnostics.HTTPResult(value: "HTTP 404", issue: offline)
        #expect(ConnectionDiagnostics.refineUpgrade(upgrade, with: tunnel, at: publicServer) == offline)
        #expect(!offline.permitsRetry)
        #expect(offline.detail.contains("恢复原有隧道"))

        let listening = ConnectionDiagnostics.HTTPResult(value: "Engine.IO 4 轮询可达", issue: nil)
        let missingUpgrade = ConnectionDiagnostics.refineUpgrade(upgrade, with: listening, at: publicServer)
        #expect(missingUpgrade.kind == .upgrade)
        #expect(missingUpgrade.detail.contains("轮询已通过"))

        let untrusted = ConnectionIssue.network(URLError(.serverCertificateUntrusted), phase: .upgrade)
        #expect(ConnectionDiagnostics.refineUpgrade(untrusted, with: listening, at: publicServer) == untrusted)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_PROXY"] != nil))
    @MainActor
    func testRealTransportDropReauthenticatesAndRestoresRoom() async throws {
        let variables = ProcessInfo.processInfo.environment
        let address = try #require(variables["UNI_TEST_PROXY"])
        let endpoint = try ServerAddress(address)
        let controller = try #require(variables["UNI_TEST_CONTROL"].flatMap(URL.init(string:)))
        guard endpoint.isLoopback, endpoint.url.scheme == "http",
              controller.scheme == "http", controller.host == "127.0.0.1" else {
            Issue.record("Use the loopback fixture controller")
            return
        }
        let report = await ConnectionDiagnostics.check(endpoint)
        #expect(report.issue == nil)
        #expect(report.http.contains("Engine.IO 4"))
        let chat = ChatSession()
        defer { chat.logOut() }
        chat.logIn(address: address, account: "native_alpha", password: "Local-Fixture-Password", remember: false)
        try await eventually("authenticated proxy socket") { chat.targets.contains { $0.serverID == "club-91" } }
        chat.open(try #require(chat.targets.first { $0.serverID == "club-91" }))
        try await eventually("initial room") { chat.room?.id == "club-91" }
        let owner = try #require(chat.user?.id)

        var drop = URLRequest(url: controller)
        drop.httpMethod = "POST"
        let (closed, _) = try await URLSession.shared.data(for: drop)
        #expect(Int(String(decoding: closed, as: UTF8.self)) == 1)
        do {
            try await eventually("first backoff state") {
                if case .retrying(1, _) = chat.connectionStatus { return true }
                return false
            }
        } catch {
            Issue.record("Drop state: \(chat.connectionStatus.label) · \(chat.connectionIssue?.detail ?? "no issue")")
            throw error
        }
        try await eventually("reauthenticated only the original identity and room") {
            chat.user?.id == owner && chat.room?.id == "club-91" && chat.connectionStatus == .connected
        }
        chat.setDraft("未发送的草稿", in: "club-91")
        let unique = "fidelity-confirm-" + UUID().uuidString
        var lost = false
        chat.send(unique) { if case .uncertain = $0 { lost = true } }
        try await eventually("lost ACK recovery with authoritative message in restored history") {
            lost && chat.unconfirmedRoomIDs.contains("club-91") && chat.room?.id == "club-91" &&
                chat.messages.contains { $0.text == unique }
        }
        #expect(chat.draft(in: "club-91") == "未发送的草稿")
        let originalID = try #require(chat.messages.first { $0.text == unique }?.id)
        var recovered = false
        chat.retryUnconfirmed { if case .confirmed = $0 { recovered = true } }
        try await eventually("retry receives a duplicate ACK from the server") { recovered }
        #expect(!chat.unconfirmedRoomIDs.contains("club-91"))
        #expect(chat.messages.filter { $0.text == unique }.map(\.id) == [originalID])
        chat.willSleep()
        #expect(chat.connectionStatus == .sleeping)
        #expect(chat.user == nil)
        chat.didWake()
        try await eventually("new authenticated socket after simulated wake") {
            chat.user?.id == owner && chat.room?.id == "club-91"
        }
        chat.logOut()
        #expect(!chat.reconnectNow())
        #expect(chat.draft(in: "club-91").isEmpty)
        #expect(chat.unconfirmedRoomIDs.isEmpty)
    }

    @MainActor
    private func eventually(_ description: String, until predicate: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(6))
        while !predicate() {
            if clock.now >= deadline { throw Failure.timeout(description) }
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private enum Failure: Error { case timeout(String) }
}
