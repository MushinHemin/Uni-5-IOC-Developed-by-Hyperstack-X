import AVFoundation
import AppKit
import CoreMedia
import Foundation

let arguments = CommandLine.arguments
guard (3...6).contains(arguments.count) else {
    fputs("Usage: sample-native-frames.swift recording.mov output [start] [end] [step]\n", stderr)
    exit(2)
}
let input = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2])
let asset = AVURLAsset(url: input)
guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
let duration = try await asset.load(.duration).seconds
let first = arguments.count > 3 ? Double(arguments[3]) ?? -1 : 0
let last = arguments.count > 4 ? Double(arguments[4]) ?? -1 : duration
let step = arguments.count > 5 ? Double(arguments[5]) ?? -1 : 0.1
guard first.isFinite, last.isFinite, step.isFinite, first >= 0, first < last, last <= duration, step > 0,
      (last - first) / step <= 2500 else { throw CocoaError(.fileReadCorruptFile) }
let dimensions = try await track.load(.naturalSize)
let nominal = try await track.load(.nominalFrameRate)
let reader = try AVAssetReader(asset: asset)
let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
reader.add(trackOutput)
guard reader.startReading() else { throw reader.error! }
var times: [Double] = []
while let buffer = trackOutput.copyNextSampleBuffer() {
    times.append(CMSampleBufferGetPresentationTimeStamp(buffer).seconds)
}
times.sort()
let gaps = zip(times, times.dropFirst()).map { 1000 * ($0.1 - $0.0) }.sorted()
guard !gaps.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
let generator = AVAssetImageGenerator(asset: asset)
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero
generator.appliesPreferredTrackTransform = true
generator.maximumSize = CGSize(width: 590, height: 370)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var samplePoints: [[String: Double]] = []
for (index, requested) in stride(from: first, to: last, by: step).enumerated() {
    do {
        let (image, actual) = try await generator.image(at: CMTime(seconds: requested, preferredTimescale: 600))
        guard let imageData = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
        try imageData.write(to: output.appendingPathComponent(String(format: "frame-%03d.png", index + 1)))
        samplePoints.append(["index": Double(index + 1), "request_s": requested, "actual_s": actual.seconds])
    } catch {
        fputs("\(input.lastPathComponent) \(requested) \(error.localizedDescription)\n", stderr)
    }
}
let report: [String: Any] = [
    "file": input.lastPathComponent, "duration_s": duration, "pixel_width": dimensions.width, "pixel_height": dimensions.height,
    "nominal_fps": nominal, "video_samples": times.count, "pts_gap_p50_ms": gaps[gaps.count / 2],
    "pts_gap_p95_ms": gaps[Int(Double(gaps.count - 1) * 0.95)], "frames": samplePoints
]
try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("capture.json"))
