import Foundation
import Testing
@testable import UniAudioCore

@MainActor
struct UniAudioCoreTests {
    @Test
    func typedVoicePayloadAndPermissionDenial() async throws {
        let bytes = Data([0x41, 0x0b, 0x30])
        let encoded = bytes.base64EncodedString()
        #expect(UniVoiceSession.decodeMedia("data:audio/mp4;base64," + encoded, limit: 3) == bytes)
        #expect(UniVoiceSession.decodeMedia("data:audio/webm;codecs=opus;base64," + encoded, limit: 3) == bytes)
        #expect(UniVoiceSession.decodeMedia("data:image/png;base64," + encoded, limit: 3) == nil)
        #expect(UniVoiceSession.decodeMedia("data:audio/mp4;base64," + encoded, limit: 2) == nil)
        let session = UniVoiceSession(maximumBytes: 3, microphoneAccess: { false })
        session.start()
        let deadline = ContinuousClock.now + .seconds(2)
        while session.captureInProgress && ContinuousClock.now < deadline { await Task.yield() }
        #expect(!session.captureInProgress)
        #expect(session.notice?.contains("麦克风") == true)
        #expect(session.clip == nil)
        session.selectSpeed(1.5)
        session.selectSpeed(50)
        #expect(session.speed == 1.5)
        session.reset()
        #expect(session.notice == nil)
    }
}
