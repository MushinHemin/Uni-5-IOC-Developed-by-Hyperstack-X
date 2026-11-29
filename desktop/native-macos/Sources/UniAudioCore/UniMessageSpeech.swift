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
    private var activeUtterance: ObjectIdentifier?
    private(set) var phase: Phase = .idle

    enum Phase {
        case idle, scheduled, playing
    }
    private var cooldown = MessageSpeechCooldown()

    public func speak(_ text: String) {
        guard !text.isEmpty else { return }
        guard cooldown.accept(at: ContinuousClock.now) else {
            Self.logger.debug("Manual speech request suppressed by cooldown")
            return
        }
        stop()
        let output = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        synthesizer = output
        activeUtterance = ObjectIdentifier(utterance)
        phase = .scheduled
        output.delegate = self
        output.speak(utterance)
    }

    public func stop() {
        let output = synthesizer
        releaseOutput()
        output?.stopSpeaking(at: .immediate)
    }

    private func releaseOutput() {
        synthesizer?.delegate = nil
        synthesizer = nil
        activeUtterance = nil
        phase = .idle
    }

    private func receive(_ update: Phase, output: ObjectIdentifier, utterance: ObjectIdentifier) {
        guard synthesizer.map(ObjectIdentifier.init) == output, activeUtterance == utterance else { return }
        if update == .idle {
            releaseOutput()
        } else {
            phase = update
            Self.logger.info("Native system speech playback started")
        }
    }

    private nonisolated func deliver(_ update: Phase, from output: AVSpeechSynthesizer, utterance: AVSpeechUtterance) {
        let outputID = ObjectIdentifier(output)
        let utteranceID = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.receive(update, output: outputID, utterance: utteranceID)
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        deliver(.playing, from: synthesizer, utterance: utterance)
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        deliver(.idle, from: synthesizer, utterance: utterance)
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        deliver(.idle, from: synthesizer, utterance: utterance)
    }
}
