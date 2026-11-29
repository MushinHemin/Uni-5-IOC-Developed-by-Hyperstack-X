import AVFoundation
import Foundation

final class AudioResult: @unchecked Sendable {
    private let lock = NSLock()
    private var audio = (frames: 0, peak: Float(0), finished: false)

    func consume(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard buffer.frameLength > 0 else {
            audio.finished = true
            return
        }
        let count = Int(buffer.frameLength)
        audio.frames += count
        if let samples = buffer.floatChannelData?[0] {
            for frame in 0..<count { audio.peak = max(audio.peak, abs(samples[frame])) }
        } else if let samples = buffer.int16ChannelData?[0] {
            for frame in 0..<count { audio.peak = max(audio.peak, abs(Float(samples[frame]) / 32768)) }
        }
    }

    func snapshot() -> (frames: Int, peak: Float, finished: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return audio
    }
}

let speech = AVSpeechSynthesizer()
let utterance = AVSpeechUtterance(string: "这是 Uni 消息朗读测试。")
utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
let audio = AudioResult()
speech.write(utterance) { if let pcm = $0 as? AVAudioPCMBuffer { audio.consume(pcm) } }
let deadline = Date().addingTimeInterval(8)
while !audio.snapshot().finished && Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
let result = audio.snapshot()
print("voice=\(utterance.voice?.language ?? "system") frames=\(result.frames) peak=\(result.peak) finished=\(result.finished)")
// Some macOS voices deliver PCM but do not send the empty end-of-stream buffer.
// This probe verifies that the requested Chinese voice synthesized non-silent audio.
if result.frames == 0 || result.peak <= 0.001 { exit(1) }
