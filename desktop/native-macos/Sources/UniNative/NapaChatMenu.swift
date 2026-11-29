import AppKit
import SwiftUI

struct NapaMessageMenu {
    enum Kind: Equatable { case message, operations, reaction }
    var kind: Kind
    let messageID: String
    let source: CGPoint
    var started = ContinuousClock.now

    func origin(in viewport: CGSize, size: CGSize) -> CGPoint {
        let reaction = kind == .reaction
        let margin: CGFloat = reaction ? 8 : 10
        let x = reaction ? source.x - size.width / 2 : source.x
        let y = reaction ? source.y - size.height - 12 : source.y
        return CGPoint(x: max(margin, min(x, viewport.width - size.width - margin)),
                       y: max(margin, min(y, viewport.height - size.height - margin)))
    }
}

struct NapaMenuRow: View {
    @Environment(\.napa) private var style
    let title: String
    let icon: String
    let action: () -> Void
    @NapaState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                NapaIcon(name: icon)
                Text(title)
                Spacer(minLength: 0)
            }
            .font(.system(size: 14))
            .padding(.horizontal, 10).frame(height: 34)
            .background(style.blue.opacity(hover ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: hover && !style.reduceMotion ? 2 : 0)
        .onHover { hover = $0 }
        .animation(style.motion.webControl, value: hover)
    }
}

struct NapaReactionChoice: View {
    @Environment(\.napa) private var style
    let reaction: String
    let action: () -> Void
    @NapaState private var hover = false

    var body: some View {
        Button(action: action) {
            Text(reaction).font(.system(size: 19))
                .frame(width: 34, height: 34)
                .background(style.tint.opacity(hover ? 0.35 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(reaction)
        .scaleEffect(hover && !style.reduceMotion ? 1.08 : 1)
        .offset(y: hover && !style.reduceMotion ? -2 : 0)
        .onHover { hover = $0 }
        .animation(style.motion.webControl, value: hover)
    }
}

struct NapaRightClickTarget: NSViewRepresentable {
    let action: (CGPoint) -> Void

    func makeNSView(context: Context) -> HitTarget { HitTarget() }

    func updateNSView(_ view: HitTarget, context: Context) { view.action = action }

    final class HitTarget: NSView {
        var action: ((CGPoint) -> Void)?
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown ||
                    (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) { open(event) }
        override func mouseDown(with event: NSEvent) { open(event) }

        private func open(_ event: NSEvent) {
            action?(convert(event.locationInWindow, from: nil))
        }
    }
}

struct NapaMenuEscape: NSViewRepresentable {
    let dismiss: () -> Void

    func makeNSView(context: Context) -> KeyTarget { KeyTarget() }

    func updateNSView(_ view: KeyTarget, context: Context) { view.dismiss = dismiss }

    static func dismantleNSView(_ view: KeyTarget, coordinator: Void) { view.stop() }

    final class KeyTarget: NSView {
        var dismiss: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.keyCode == 53 else { return event }
                #if UNI_CONVERGENCE_STUDIO
                ConvergenceStudio.shared.recordEscape(event)
                #endif
                self.dismiss?()
                return nil
            }
        }

        func stop() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
