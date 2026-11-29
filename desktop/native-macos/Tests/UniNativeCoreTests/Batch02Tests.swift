import Foundation
import Testing
import UniMotionEngine
import UniNativeCore
@testable import UniAudioCore

struct Batch02Tests {
    @Test
    func authAndHomeMotionMatchWebKeyframes() {
        let auth = UniMotion.WebEntrance.authForm
        #expect(auth.duration == 0.24)
        #expect(auth.sample(elapsed: 0).opacity == 0.75)
        #expect(auth.sample(elapsed: 0).y == 6)
        #expect(auth.sample(elapsed: 0).scale == 0.99)
        // Fresh 50 ms samples from this Web fixture's formSwitch CSS animation.
        #expect(abs(auth.sample(elapsed: 0.05).opacity - 0.922751) < 0.002)
        #expect(auth.sample(elapsed: 0.24).opacity == 1)
        #expect(auth.sample(elapsed: 0.24).y == 0)
        let card = UniMotion.WebEntrance.homeCard
        #expect(card.duration == 0.42)
        #expect(card.sample(elapsed: -0.06).opacity == 0)
        #expect(card.sample(elapsed: 0).y == 18)
        #expect(card.sample(elapsed: 0.42).scale == 1)
        let menu = UniMotion.WebEntrance.menu
        #expect(menu.duration == 0.16)
        #expect(menu.sample(elapsed: 0).scale == 0.94)
        #expect(menu.sample(elapsed: 0.10).scale > 1)
        #expect(menu.sample(elapsed: 0.16).y == 0)
    }

    @Test
    func recallIsLimitedToOwnRecentNonCallMessage() throws {
        let timestamp = "2026-11-29T00:00:00.000Z"
        let sent = try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(timestamp)
        func message(_ type: String, recalled: Bool = false) throws -> UniMessage {
            let payload = [
                "id": "fixture", "roomId": "fixture-room", "userId": "author", "username": "Author",
                "timestamp": timestamp, "type": type, "recalled": recalled
            ] as [String: Any]
            let data = try JSONSerialization.data(withJSONObject: payload)
            return try JSONDecoder().decode(UniMessage.self, from: data)
        }
        let text = try message("text")
        #expect(text.canRecall(by: "author", at: sent + 120))
        #expect(!text.canRecall(by: "author", at: sent + 120.01))
        #expect(!text.canRecall(by: "other", at: sent))
        #expect(try !message("call").canRecall(by: "author", at: sent))
        #expect(try !message("text", recalled: true).canRecall(by: "author", at: sent))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["UNI_TEST_STUDIO_SPEECH"] == "1"))
    @MainActor
    func systemSpeechFinishesAndCancels() async throws {
        let playback = UniMessageSpeech()
        defer { playback.stop() }

        for text in ["本机合成测试。", "Speech playback.", "网页和 Native 互通。"] {
            playback.speak(text)
            #expect(playback.phase == .scheduled)
            try await waitForSpeech(playback, .playing)
            playback.speak("重复请求不会打断正在播放的内容。")
            #expect(playback.phase == .playing)
            try await waitForSpeech(playback, .idle)
            try await Task.sleep(for: .milliseconds(2_200))
        }

        playback.speak(String(repeating: "长消息 Long message。", count: 100))
        try await waitForSpeech(playback, .playing)
        playback.stop()
        #expect(playback.phase == .idle)
        try await Task.sleep(for: .milliseconds(150))
        #expect(playback.phase == .idle)
    }

    @MainActor
    private func waitForSpeech(_ playback: UniMessageSpeech, _ phase: UniMessageSpeech.Phase) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while playback.phase != phase && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        try #require(playback.phase == phase)
    }

    @Test
    func speechCooldownRejectsRepeatUntilWebIntervalExpires() {
        let now = ContinuousClock.now
        var gate = MessageSpeechCooldown()
        let results = [0, 500, 2_199, 2_200, 2_400].map { offset in
            gate.accept(at: now + .milliseconds(offset))
        }
        #expect(results == [true, false, false, true, false])
    }
}
