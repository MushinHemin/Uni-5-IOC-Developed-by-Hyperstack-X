import AVFoundation
import Combine
import OSLog

struct MessageSpeechCooldown {
    private var availableAt: ContinuousClock.Instant?

    mutating func accept(at now: ContinuousClock.Instant) -> Bool {
        if let availableAt, now < availableAt { return false }
        availableAt = now + .milliseconds(2_200)
        return true
    }
}

@MainActor
public final class UniMessageSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private nonisolated static let logger = Logger(subsystem: "com.hyperstackx.uni.native", category: "MessageSpeech")
    private var synthesizer: AVSpeechSynthesizer?
    private var cooldown = MessageSpeechCooldown()

    public func speak(_ text: String) {
        guard !text.isEmpty else { return }
        guard cooldown.accept(at: ContinuousClock.now) else {
            Self.logger.debug("Manual speech request suppressed by cooldown")
            return
        }
        let output = synthesizer ?? AVSpeechSynthesizer()
        synthesizer = output
        output.delegate = self
        output.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        output.speak(utterance)
    }

    public func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Self.logger.info("Native system speech playback started")
    }
}
