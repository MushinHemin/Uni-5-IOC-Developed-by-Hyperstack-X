import AppKit
import QuartzCore
import SwiftUI

@MainActor
public final class DisplayIntervals {
    public struct Summary {
        public let sampleCount: Int
        public let callbacksPerSecond: Double
        public let p95Millis: Double
        public let p99Millis: Double
        public let lateFraction: Double
    }

    private var intervals: [Double] = []
    private var cursor = 0
    private var previousTime: CFTimeInterval?
    private var expected: Double?

    public init() {}

    fileprivate func record(_ link: CADisplayLink) {
        let next = link.timestamp
        defer { previousTime = next }
        guard let previousTime, next > previousTime, next - previousTime < 0.5 else { return }
        let period = link.targetTimestamp - next
        if period > 0 { expected = period }
        if intervals.count < 240 { intervals.append(next - previousTime) }
        else {
            intervals[cursor] = next - previousTime
            cursor = (cursor + 1) % intervals.count
        }
    }

    fileprivate func pause() { previousTime = nil }

    public func summary() -> Summary? {
        guard intervals.count >= 5, let expected, expected > 0 else { return nil }
        let sorted = intervals.sorted()
        func percentile(_ p: Double) -> Double {
            sorted[min(sorted.count - 1, Int((Double(sorted.count) * p).rounded(.up)) - 1)] * 1_000
        }
        let late = intervals.filter { $0 > expected * 1.5 }.count
        return Summary(sampleCount: intervals.count,
                       callbacksPerSecond: Double(intervals.count) / intervals.reduce(0, +),
                       p95Millis: percentile(0.95), p99Millis: percentile(0.99),
                       lateFraction: Double(late) / Double(intervals.count))
    }

    public func reset() {
        intervals.removeAll(keepingCapacity: true)
        cursor = 0
        previousTime = nil
        expected = nil
    }
}

public struct DisplayIntervalProbe: NSViewRepresentable {
    let intervals: DisplayIntervals

    public init(_ intervals: DisplayIntervals) { self.intervals = intervals }

    public func makeNSView(context: Context) -> Probe { Probe(intervals) }
    public func updateNSView(_ view: Probe, context: Context) {}
    public static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }

    public final class Probe: NSView {
        private let intervals: DisplayIntervals
        private var link: CADisplayLink?

        init(_ intervals: DisplayIntervals) {
            self.intervals = intervals
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            let link = displayLink(target: self, selector: #selector(frame(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        fileprivate func stop() {
            link?.invalidate()
            link = nil
            intervals.pause()
        }

        @objc private func frame(_ link: CADisplayLink) {
            guard NSApp.isActive, window?.occlusionState.contains(.visible) == true else {
                intervals.pause()
                return
            }
            intervals.record(link)
        }
    }
}
