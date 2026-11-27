import Foundation
import Testing
@testable import UniNativeCore

struct UniNativeCoreTests {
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
