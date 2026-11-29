import SwiftUI
import UniMotionEngine

// Values shared by the desktop surfaces in public/index.html and napa-transparency.css.
enum NapaTokens {
    static let controlHeight: CGFloat = 42
    static let toolbarHeight: CGFloat = 36
    static let fieldSize: CGFloat = 16
    static let groupGap: CGFloat = 14
    static let controlGap: CGFloat = 8
    static let mutedSize: CGFloat = 13
    static let panelPadding: CGFloat = 24
    static let controlRadius: CGFloat = 28
    static let focusStroke: CGFloat = 1
    static let focusHalo: CGFloat = 2

    static func windowRadius(viewport: CGFloat) -> CGFloat { min(48, max(36, viewport * 0.033)) }
    static func cardRadius(viewport: CGFloat) -> CGFloat { min(40, max(30, viewport * 0.029)) }
    static func dialogRadius(viewport: CGFloat) -> CGFloat { min(42, max(30, viewport * 0.03)) }

    enum Auth {
        static let width: CGFloat = 420
        static let tabHeight: CGFloat = 38
        static let formGap: CGFloat = 10
        static let connectionGap: CGFloat = 13
        static let fieldPadding: CGFloat = 12
        static let titleSize: CGFloat = 22
        static let titleGap: CGFloat = 8
        static let descriptionHeight: CGFloat = 24
        static let descriptionGap: CGFloat = 18
        static let errorHeight: CGFloat = 20
        static let footerGap: CGFloat = 16
    }

    enum Home {
        static let badge: CGFloat = 54
        static let badgeRadius: CGFloat = 24
        static let cardPadding: CGFloat = 22
        static let titleSize: CGFloat = 24
        static let tagHeight: CGFloat = 28
        static let entranceInterval: Double = 0.060
    }

    static func authField(dark: Bool) -> Color {
        dark ? Color(hex: 0x0c1629).opacity(0.58) : Color(hex: 0xebf2f9).opacity(0.30)
    }

    static func authFieldFocus(dark: Bool) -> Color {
        dark ? Color(hex: 0x182238).opacity(0.86) : .white.opacity(0.90)
    }

    static func tagFill(dark: Bool) -> Color {
        Color(hex: dark ? 0x141d2f : 0xebf2f9).opacity(0.32)
    }
}

private struct NapaEntrance: ViewModifier {
    @Environment(\.napa) private var style
    let entrance: UniMotion.WebEntrance
    let start: ContinuousClock.Instant?
    let delay: Double
    let anchor: UnitPoint
    let evidenceID: String?
    @NapaState private var finished: ContinuousClock.Instant?

    func body(content: Content) -> some View {
        let active = !style.reduceMotion && start != nil && start != finished
        let speed = style.motion.speed
        TimelineView(.animation(paused: !active)) { _ in
            let now = ContinuousClock.now
            let duration = start.map { $0.duration(to: now).components }
            let age = duration.map { Double($0.seconds) + Double($0.attoseconds) / 1e18 } ?? 0
            let elapsed = active ? age * speed - delay : entrance.duration
            let frame = entrance.sample(elapsed: elapsed)
            #if UNI_CONVERGENCE_STUDIO
            let _ = ConvergenceStudio.shared.recordSample(evidenceID, frame: frame, active: active, elapsed: elapsed)
            #endif
            content
                .scaleEffect(frame.scale, anchor: anchor)
                .offset(y: frame.y)
                .opacity(frame.opacity)
        }
        .task(id: active ? start : nil) {
            guard active, let start else { return }
            let deadline = start.advanced(by: .seconds((delay + entrance.duration) / speed))
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            finished = start
        }
    }
}

extension View {
    func napaEntrance(_ entrance: UniMotion.WebEntrance, start: ContinuousClock.Instant?, delay: Double = 0,
                      anchor: UnitPoint = .center, evidenceID: String? = nil) -> some View {
        modifier(NapaEntrance(entrance: entrance, start: start, delay: delay, anchor: anchor, evidenceID: evidenceID))
    }
}
