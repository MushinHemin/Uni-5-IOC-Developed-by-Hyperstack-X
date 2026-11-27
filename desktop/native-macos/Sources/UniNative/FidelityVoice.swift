import AVFoundation
import SwiftUI
import UniNativeCore

@MainActor
final class FidelityVoice: ObservableObject {
    struct Clip {
        let data: Data
        let seconds: Int
    }

    @Published private(set) var isRecording = false
    @Published private(set) var playingID: String?
    @Published private(set) var clip: Clip?
    @Published var notice: String?

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var recordingDeadline: Task<Void, Never>?
    private var playbackDeadline: Task<Void, Never>?
    private var permissionTask: Task<Void, Never>?

    func start() {
        guard recorder == nil, permissionTask == nil else { return }
        notice = nil
        stopPlayback()
        permissionTask = Task { [weak self] in
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard let self, !Task.isCancelled else { return }
            permissionTask = nil
            guard granted else {
                notice = "请在系统设置的「隐私与安全性 › 麦克风」中允许 Uni Native 录音。"
                return
            }

            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
            do {
                let device = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 24_000,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 48_000
                ])
                guard device.record(forDuration: 120) else { throw CocoaError(.fileWriteUnknown) }
                recorder = device
                isRecording = true
                recordingDeadline = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(120)) } catch { return }
                    self?.finish()
                }
            } catch {
                try? FileManager.default.removeItem(at: url)
                notice = "无法启动录音，请检查麦克风是否可用。"
            }
        }
    }

    func finish() {
        guard let recorder else { return }
        recorder.stop()
        defer { removeRecording() }
        guard let data = try? Data(contentsOf: recorder.url), !data.isEmpty,
              data.count <= ChatSession.maximumVoiceBytes,
              let captured = try? AVAudioPlayer(data: data), captured.duration >= 0.3 else {
            notice = "录音过短或无法读取。"
            return
        }
        clip = Clip(data: data, seconds: Int(min(120, max(1, captured.duration.rounded()))))
    }

    func clearClip() {
        if playingID == "draft" { stopPlayback() }
        clip = nil
    }

    func reset() {
        permissionTask?.cancel()
        permissionTask = nil
        recorder?.stop()
        removeRecording()
        stopPlayback()
        clip = nil
        notice = nil
    }

    private func removeRecording() {
        recordingDeadline?.cancel()
        recordingDeadline = nil
        if let url = recorder?.url { try? FileManager.default.removeItem(at: url) }
        recorder = nil
        isRecording = false
    }

    func togglePlayback(id: String, content: String) {
        if playingID == id { stopPlayback(); return }
        guard let comma = content.firstIndex(of: ","), content.hasPrefix("data:audio/"),
              content.count < (ChatSession.maximumVoiceBytes * 4 / 3) + 256,
              let data = Data(base64Encoded: String(content[content.index(after: comma)...])) else {
            notice = "无法读取这条语音。"
            return
        }
        play(id: id, data: data)
    }

    func preview() {
        if playingID == "draft" { stopPlayback(); return }
        if let clip { play(id: "draft", data: clip.data) }
    }

    private func play(id: String, data: Data) {
        stopPlayback()
        notice = nil
        do {
            let candidate = try AVAudioPlayer(data: data)
            guard candidate.play() else { throw CocoaError(.fileReadCorruptFile) }
            player = candidate
            playingID = id
            let duration = candidate.duration
            playbackDeadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                self?.stopPlayback()
            }
        } catch {
            notice = "当前系统无法播放这条语音的编码。"
        }
    }

    private func stopPlayback() {
        playbackDeadline?.cancel()
        playbackDeadline = nil
        player?.stop()
        player = nil
        playingID = nil
    }
}
