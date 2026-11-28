import AVFoundation
import Combine
import Foundation

@MainActor
public final class VoiceTelemetry: ObservableObject {
    @Published public fileprivate(set) var recordingLevels: [Double] = []
    @Published public fileprivate(set) var playbackPosition = 0.0
    @Published public fileprivate(set) var playbackDuration = 0.0
}

@MainActor
public final class UniVoiceSession: ObservableObject {
    public static let version = "1.1"

    public struct Clip {
        public let data: Data
        public let seconds: Int
    }

    @Published public private(set) var isRecording = false
    @Published public private(set) var isPaused = false
    @Published public private(set) var isRequesting = false
    @Published public private(set) var recordingSeconds = 0
    @Published public private(set) var playingID: String?
    @Published public private(set) var speed: Float = 1
    @Published public private(set) var clip: Clip?
    @Published public var notice: String?
    public var mayRecord: () -> Bool = { true }

    public let telemetry = VoiceTelemetry()

    private let maximumBytes: Int
    private let microphoneAccess: () async -> Bool
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var recordingTimer: Task<Void, Never>?
    private var playbackTimer: Task<Void, Never>?
    private var permissionTask: Task<Void, Never>?

    public convenience init(maximumBytes: Int) {
        self.init(maximumBytes: maximumBytes, microphoneAccess: {
            await AVCaptureDevice.requestAccess(for: .audio)
        })
    }

    init(maximumBytes: Int, microphoneAccess: @escaping () async -> Bool) {
        self.maximumBytes = maximumBytes
        self.microphoneAccess = microphoneAccess
    }

    public var captureInProgress: Bool { isRecording || isRequesting }

    public func start() {
        guard recorder == nil, permissionTask == nil else { return }
        guard mayRecord() else { notice = "通话期间无法录制语音消息。"; return }
        notice = nil
        stopPlayback()
        isRequesting = true
        permissionTask = Task { [weak self] in
            guard let self else { return }
            let granted = await microphoneAccess()
            guard !Task.isCancelled else { return }
            permissionTask = nil
            isRequesting = false
            guard granted else {
                notice = "请在系统设置的「隐私与安全性 › 麦克风」中允许 Uni Native 录音。"
                return
            }
            guard mayRecord() else { notice = "通话期间无法录制语音消息。"; return }
            startRecording()
        }
    }

    private func startRecording() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        do {
            let device = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 48_000
            ])
            device.isMeteringEnabled = true
            guard device.record() else { throw CocoaError(.fileWriteUnknown) }
            recorder = device
            recordingSeconds = 0
            telemetry.recordingLevels = []
            isRecording = true
            startMeter()
        } catch {
            try? FileManager.default.removeItem(at: url)
            notice = "无法启动录音，请检查麦克风是否可用。"
        }
    }

    public func pauseOrResume() {
        guard let recorder, isRecording else { return }
        if isPaused {
            guard mayRecord(), recorder.record() else { notice = "暂时无法恢复录音。"; return }
            isPaused = false
            startMeter()
        } else {
            recorder.pause()
            isPaused = true
            recordingTimer?.cancel()
        }
    }

    public func cancelRecording() {
        permissionTask?.cancel()
        permissionTask = nil
        isRequesting = false
        recorder?.stop()
        removeRecording()
    }

    public func finish() {
        guard let recorder else { return }
        recorder.stop()
        defer { removeRecording() }
        guard let data = try? Data(contentsOf: recorder.url), !data.isEmpty, data.count <= maximumBytes,
              let captured = try? AVAudioPlayer(data: data), captured.duration >= 0.3 else {
            notice = "录音过短或无法读取。"
            return
        }
        clip = Clip(data: data, seconds: Int(min(120, max(1, captured.duration.rounded()))))
    }

    public func clearClip() {
        if playingID == "draft" { stopPlayback() }
        clip = nil
    }

    public func reset() {
        cancelRecording()
        stopPlayback()
        clip = nil
        notice = nil
    }

    private func startMeter() {
        recordingTimer?.cancel()
        recordingTimer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, let recorder, !isPaused else { return }
                guard recorder.isRecording else {
                    finish()
                    notice = "音频设备中断，已结束当前录音。"
                    return
                }
                let duration = recorder.currentTime
                if duration >= 119.9 {
                    finish()
                    return
                }
                let seconds = Int(duration.rounded(.down))
                if seconds != recordingSeconds { recordingSeconds = seconds }
                recorder.updateMeters()
                let level = Double(recorder.averagePower(forChannel: 0))
                var levels = telemetry.recordingLevels
                if levels.count >= 25 { levels.removeFirst() }
                levels.append(min(1, max(0, pow(10, level / 40))))
                telemetry.recordingLevels = levels
            }
        }
    }

    private func removeRecording() {
        recordingTimer?.cancel()
        recordingTimer = nil
        if let url = recorder?.url { try? FileManager.default.removeItem(at: url) }
        recorder = nil
        isPaused = false
        isRecording = false
        telemetry.recordingLevels = []
        recordingSeconds = 0
    }

    public func togglePlayback(id: String, content: String) {
        if playingID == id { stopPlayback(); return }
        guard let data = Self.decodeMedia(content, limit: maximumBytes) else {
            notice = "无法读取这条语音。"
            return
        }
        play(id: id, data: data)
    }

    static func decodeMedia(_ content: String, limit: Int) -> Data? {
        let headers = ["audio/mp4", "audio/mpeg", "audio/wav", "audio/webm", "audio/ogg"]
        guard content.hasPrefix("data:audio/"), content.utf8.count <= (limit * 4 + 2) / 3 + 256,
              let comma = content.firstIndex(of: ",") else { return nil }
        let header = content[content.index(content.startIndex, offsetBy: 5)..<comma].split(separator: ";")
        guard let mime = header.first, headers.contains(String(mime)), header.last == "base64",
              let data = Data(base64Encoded: String(content[content.index(after: comma)...])),
              !data.isEmpty, data.count <= limit else { return nil }
        return data
    }

    public func preview() {
        if playingID == "draft" { stopPlayback(); return }
        if let clip { play(id: "draft", data: clip.data) }
    }

    public func seek(to seconds: Double) {
        guard let player, seconds.isFinite else { return }
        let position = max(0, min(player.duration, seconds))
        player.currentTime = position
        telemetry.playbackPosition = position
    }

    public func selectSpeed(_ rate: Float) {
        guard [Float(0.75), 1, 1.25, 1.5, 2].contains(rate) else { return }
        speed = rate
        player?.rate = rate
    }

    private func play(id: String, data: Data) {
        stopPlayback()
        notice = nil
        do {
            let candidate = try AVAudioPlayer(data: data)
            candidate.enableRate = true
            candidate.rate = speed
            guard candidate.play() else { throw CocoaError(.fileReadCorruptFile) }
            player = candidate
            playingID = id
            telemetry.playbackDuration = candidate.duration
            playbackTimer = Task { [weak self, weak candidate] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    guard let self, let candidate else { return }
                    guard candidate.isPlaying else { stopPlayback(); return }
                    telemetry.playbackPosition = candidate.currentTime
                }
            }
        } catch {
            notice = "当前系统无法播放这条语音的编码。"
        }
    }

    private func stopPlayback() {
        playbackTimer?.cancel()
        playbackTimer = nil
        player?.stop()
        player = nil
        playingID = nil
        telemetry.playbackPosition = 0
        telemetry.playbackDuration = 0
    }
}
