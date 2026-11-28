import Foundation

public struct ClassicUnlock {
    private var taps = 0
    private var lastTap: ContinuousClock.Instant?
    public private(set) var revealed = false

    public init() {}

    public mutating func registerTap(slider: Double, now: ContinuousClock.Instant = .now) {
        guard slider <= 0.001 else { reset(); return }
        if revealed { return }
        if let lastTap, lastTap.duration(to: now) > .seconds(2) { taps = 0 }
        lastTap = now
        taps += 1
        revealed = taps >= 5
    }

    public mutating func reset() {
        taps = 0
        lastTap = nil
        revealed = false
    }
}
