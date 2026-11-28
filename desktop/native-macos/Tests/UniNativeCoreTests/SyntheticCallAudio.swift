import AudioToolbox
import Foundation
import LiveKitWebRTC

// Test-only PCM source and sink. It cannot access a capture device or speakers.
final class SyntheticCallAudio: NSObject, LKRTCAudioDevice {
    let deviceInputSampleRate = 48_000.0
    let inputIOBufferDuration = 0.01
    let inputNumberOfChannels = 1
    let inputLatency = 0.0
    let deviceOutputSampleRate = 48_000.0
    let outputIOBufferDuration = 0.01
    let outputNumberOfChannels = 1
    let outputLatency = 0.0
    private let lock = NSLock()
    private var delegate: LKRTCAudioDeviceDelegate?
    private var generation = 0
    private var readyForRecording = false
    private var readyForPlayout = false
    private var recording = false
    private var playing = false
    private var voicedFrames = 0

    var isInitialized: Bool { lock.withLock { delegate != nil } }
    var isPlayoutInitialized: Bool { lock.withLock { readyForPlayout } }
    var isRecordingInitialized: Bool { lock.withLock { readyForRecording } }
    var isPlaying: Bool { lock.withLock { playing } }
    var isRecording: Bool { lock.withLock { recording } }
    var decodedVoiceFrames: Int { lock.withLock { voicedFrames } }

    func initialize(with delegate: LKRTCAudioDeviceDelegate) -> Bool {
        let generation = lock.withLock {
            self.delegate = delegate
            self.generation += 1
            return self.generation
        }
        let thread = Thread { [weak self] in self?.pump(generation: generation) }
        thread.name = "Uni Call isolated PCM"
        thread.start()
        return true
    }

    func terminateDevice() -> Bool {
        lock.withLock {
            delegate = nil
            readyForRecording = false
            readyForPlayout = false
            recording = false
            playing = false
        }
        return true
    }

    func initializePlayout() -> Bool { lock.withLock { readyForPlayout = true }; return true }
    func initializeRecording() -> Bool { lock.withLock { readyForRecording = true }; return true }
    func startPlayout() -> Bool { lock.withLock { playing = true }; return true }
    func stopPlayout() -> Bool { lock.withLock { playing = false }; return true }
    func startRecording() -> Bool { lock.withLock { recording = true }; return true }
    func stopRecording() -> Bool { lock.withLock { recording = false }; return true }

    private func pump(generation: Int) {
        let count = 480
        var tone = [Int16](repeating: 0, count: count)
        var output = [Int16](repeating: 0, count: count)
        var frames: Int = 0
        let clock = ContinuousClock()
        var next = clock.now
        while true {
            let status = lock.withLock { (self.generation == generation ? delegate : nil, recording, playing) }
            guard let delegate = status.0 else { return }
            autoreleasepool {
                var flags = AudioUnitRenderActionFlags()
                var timestamp = AudioTimeStamp()
                timestamp.mSampleTime = Double(frames)
                if status.1 {
                    for index in 0..<count {
                        let signal = sin(2 * .pi * 430 * Double(frames + index) / 48_000)
                        tone[index] = Int16(signal * 4_500)
                    }
                    tone.withUnsafeMutableBytes { raw in
                        var data = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                            mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                        _ = delegate.deliverRecordedData(&flags, &timestamp, 0, UInt32(count), &data, nil, nil)
                    }
                }
                if status.2 {
                    let result = output.withUnsafeMutableBytes { raw -> OSStatus in
                        var data = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                            mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                        return delegate.getPlayoutData(&flags, &timestamp, 0, UInt32(count), &data)
                    }
                    if result == noErr, output.contains(where: { abs(Int($0)) > 100 }) {
                        lock.withLock { voicedFrames += count }
                    }
                }
            }
            frames += count
            next += .milliseconds(10)
            let delay = clock.now.duration(to: next)
            if delay > .zero {
                let parts = delay.components
                Thread.sleep(forTimeInterval: Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
            } else { next = clock.now }
        }
    }
}
