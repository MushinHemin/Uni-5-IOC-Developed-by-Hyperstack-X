import Foundation
import LiveKitWebRTC
import Testing
@testable import UniCallNative
import UniNativeCore

@MainActor
struct UniCallTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_ENDPOINT"] != nil))
    func nativeVoiceRTCAndResourceLifecycle() async throws {
        let variables = ProcessInfo.processInfo.environment
        let address = try #require(variables["UNI_TEST_ENDPOINT"])
        let endpoint = try ServerAddress(address)
        try #require(endpoint.isLoopback)
        let first = ChatSession()
        let second = ChatSession()
        let audioA = SyntheticCallAudio()
        let audioB = SyntheticCallAudio()
        let caller = controller(first, audioA)
        let callee = controller(second, audioB)
        defer { first.logOut(); second.logOut() }
        let password = "Local-Fixture-Password"
        first.register(address: address, account: "rtc_a_" + suffix(), password: password, nickname: "Native RTC A", remember: false)
        second.register(address: address, account: "rtc_b_" + suffix(), password: password, nickname: "Native RTC B", remember: false)
        try await wait("device authentication") { first.supportsCalls && second.supportsCalls }
        let peer = try #require(second.user)
        let target = CallPeer(id: peer.id, displayName: peer.name, avatar: nil)

        let denied = UniCallController(session: first, microphoneAccess: { false }, makeFactory: {
            Issue.record("A denied call must not initialize media")
            return LKRTCPeerConnectionFactory(encoderFactory: nil, decoderFactory: nil, audioDevice: audioA)
        })
        denied.start(target)
        try await wait("microphone denial", seconds: 3) { denied.presentation?.phase == .ended }
        #expect(callee.presentation == nil)
        #expect(!audioA.isRecording)

        caller.start(target)
        try await wait("incoming and outgoing ringing") {
            caller.presentation?.phase == .outgoing && callee.presentation?.phase == .incoming
        }
        #expect(!audioA.isRecording && !audioB.isRecording)
        callee.end()
        try await wait("decline is propagated") {
            caller.presentation?.phase == .ended && callee.presentation?.phase == .ended
        }
        caller.start(target)
        try await wait("new ringing after decline") { callee.presentation?.phase == .incoming }
        callee.accept()
        try await wait("both peers connected and decoded actual RTP", seconds: 16) {
            caller.presentation?.phase == .connected && callee.presentation?.phase == .connected &&
                (caller.media?.receivedPackets ?? 0) > 4 && (callee.media?.receivedPackets ?? 0) > 4 &&
                audioA.decodedVoiceFrames > 0 && audioB.decodedVoiceFrames > 0
        }
        print("Native RTP A=\(caller.media?.receivedPackets ?? 0) B=\(callee.media?.receivedPackets ?? 0)")
        caller.toggleMute()
        #expect(caller.presentation?.muted == true)
        caller.toggleMute()
        #expect(caller.presentation?.muted == false)

        let countBefore = audioA.decodedVoiceFrames
        first.willSleep()
        #expect(caller.presentation?.phase == .reconnecting)
        first.didWake()
        try await wait("authenticated reconnect, new ICE round and audio", seconds: 15) {
            caller.presentation?.phase == .connected && callee.presentation?.phase == .connected &&
                audioA.decodedVoiceFrames > countBefore && (caller.media?.receivedPackets ?? 0) > 0
        }
        caller.end()
        try await wait("hangup propagated and media stopped") {
            caller.presentation?.phase == .ended && callee.presentation?.phase == .ended &&
                !audioA.isPlaying && !audioA.isRecording && !audioB.isPlaying && !audioB.isRecording
        }
        let historyTarget = try #require(first.targets.first { $0.serverID == peer.id })
        first.open(historyTarget)
        try await wait("persistent private conversation call history") {
            first.messages.contains { $0.id.hasPrefix("call:") }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_PLAYWRIGHT_MODULE"] != nil))
    func nativeVoiceWithWebClient() async throws {
        let variables = ProcessInfo.processInfo.environment
        let address = try #require(variables["UNI_TEST_ENDPOINT"])
        try #require(ServerAddress(address).isLoopback)
        let script = try #require(variables["UNI_TEST_BROWSER_SCRIPT"])
        let sandbox = try #require(variables["UNI_TEST_BROWSER_SCRATCH"])
        let native = ChatSession()
        let audio = SyntheticCallAudio()
        let call = controller(native, audio)
        defer { native.logOut() }
        native.register(address: address, account: "rtc_w_" + suffix(), password: "Local-Fixture-Password",
                        nickname: "Native Web RTC QA", remember: false)
        try await wait("native account for cross-client test") { native.supportsCalls }
        let localID = try #require(native.user?.id)

        for direction in ["receive", "dial"] {
            let folder = URL(fileURLWithPath: sandbox).appendingPathComponent("web-" + direction)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["node", script, address, folder.path, direction, localID]
            try process.run()
            defer { if process.isRunning { process.terminate() } }
            func artifact(_ name: String) -> URL { folder.appendingPathComponent(name) }
            try await wait("Web authenticated", seconds: 12) {
                FileManager.default.fileExists(atPath: artifact("web-ready.json").path)
            }
            let payload = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: artifact("web-ready.json")))
            if direction == "receive" {
                call.start(CallPeer(id: try #require(payload["id"]), displayName: "Web RTC QA", avatar: nil))
            } else {
                try await wait("incoming Web dial") { call.presentation?.phase == .incoming }
                call.accept()
            }
            let before = audio.decodedVoiceFrames
            try await wait("native decoded Web voice and sent native RTP", seconds: 12) {
                call.presentation?.phase == .connected && (call.media?.receivedPackets ?? 0) > 4 &&
                (call.media?.sentPackets ?? 0) > 4 && audio.decodedVoiceFrames > before
            }
            print("Cross-client \(direction) native sent=\(call.media?.sentPackets ?? 0) received=\(call.media?.receivedPackets ?? 0) candidate=\(call.media?.localCandidateType ?? "unreported")")
            try await wait("browser decoded native voice", seconds: 12) {
                FileManager.default.fileExists(atPath: artifact("web-media.json").path)
            }
            try Data("{}".utf8).write(to: artifact("native-media.json"), options: .atomic)
            if direction == "receive" { call.end() }
            try await wait("both apps end the call and release media", seconds: 8) {
                FileManager.default.fileExists(atPath: artifact("web-ended.json").path) &&
                    call.presentation?.phase == .ended && !audio.isPlaying && !audio.isRecording
            }
        }
    }

    private func controller(_ session: ChatSession, _ audio: SyntheticCallAudio) -> UniCallController {
        UniCallController(session: session, microphoneAccess: { true }, makeFactory: {
            LKRTCPeerConnectionFactory(encoderFactory: nil, decoderFactory: nil, audioDevice: audio)
        })
    }

    private func suffix() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    private func wait(_ step: String, seconds: Int = 7, until condition: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            if ContinuousClock.now >= end { throw TestFailure.timedOut(step) }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    private enum TestFailure: Error { case timedOut(String) }
}
