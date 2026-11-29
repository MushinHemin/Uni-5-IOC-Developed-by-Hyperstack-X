import SwiftUI

extension View {
    @ViewBuilder func convergenceTarget(_ id: String?) -> some View {
        #if UNI_CONVERGENCE_STUDIO
        if let id { background(StudioTarget(id: id).allowsHitTesting(false).accessibilityHidden(true)) }
        else { self }
        #else
        self
        #endif
    }

    @ViewBuilder func convergenceLifecycle(_ id: String) -> some View {
        #if UNI_CONVERGENCE_STUDIO
        onAppear { ConvergenceStudio.shared.recordState(id + "-appeared") }
            .onDisappear { ConvergenceStudio.shared.recordState(id + "-disappeared") }
        #else
        self
        #endif
    }
}

#if UNI_CONVERGENCE_STUDIO
import AppKit
import UniMotionEngine

@MainActor
final class ConvergenceStudio {
    static let shared = ConvergenceStudio()
    static let messageID = "aurora:群聊:939"
    private let epoch = ProcessInfo.processInfo.systemUptime
    private(set) var started = false
    private var caseID = "setup"
    private var records: [[String: Any]] = []
    private var frames: [[String: Any]] = []
    private var targets: [String: NSHashTable<NSView>] = [:]
    private var eventLabels: [Int: String] = [:]
    private var keyLabel: String?
    private var lastEscape: TimeInterval?
    private var eventNumber = 1024

    var elapsedMilliseconds: Double { relative(ProcessInfo.processInfo.systemUptime) }

    private func relative(_ uptime: Double) -> Double { (uptime - epoch) * 1_000 }

    fileprivate func register(_ view: NSView, id: String) {
        let entries = targets[id] ?? NSHashTable.weakObjects()
        entries.add(view)
        targets[id] = entries
    }

    func recordSample(_ id: String?, frame: UniMotion.WebEntrance.Sample, active: Bool, elapsed: Double) {
        guard started, caseID != "setup", let id else { return }
        frames.append(["case": caseID, "id": id, "ms": elapsedMilliseconds,
                       "opacity": frame.opacity, "y": frame.y, "scale": frame.scale,
                       "active": active, "animationMs": elapsed * 1000])
    }

    func recordState(_ id: String) {
        guard started else { return }
        records.append(["case": caseID, "id": id, "type": "state", "ms": elapsedMilliseconds])
    }

    private func view(for id: String) -> NSView? {
        targets[id]?.allObjects.first {
            $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty
        }
    }

    private func wait(_ id: String, until predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !predicate() {
            guard ContinuousClock.now < deadline else { throw Failure.timeout(id) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func click(_ target: String, label: String, right: Bool = false, waitForTarget: Bool = true) async throws {
        if waitForTarget { try await wait(target) { view(for: target) != nil } }
        guard let view = view(for: target), let window = view.window else { throw Failure.timeout(target) }
        let number = eventNumber
        eventNumber += 1
        eventLabels[number] = label
        let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type: NSEvent.EventType in right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: center, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: number,
                                              clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    func recordEscape(_ event: NSEvent) {
        guard started, event.keyCode == 53, let keyLabel, lastEscape != event.timestamp else { return }
        lastEscape = event.timestamp
        records.append(["case": caseID, "id": keyLabel, "type": "input",
                        "ms": relative(event.timestamp), "dispatchMs": elapsedMilliseconds,
                        "trigger": true, "event": event.type.rawValue])
    }

    private func escape(_ window: NSWindow, label: String) {
        keyLabel = label
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil,
                                        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                        isARepeat: false, keyCode: 53) {
            NSApp.postEvent(event, atStart: false)
        }
    }

    private func capture(_ name: String, folder: URL) async throws {
        let marker = folder.appendingPathComponent(name + ".request")
        try Data().write(to: marker, options: .atomic)
        let response = folder.appendingPathComponent(name + ".png")
        try await wait(name) { FileManager.default.fileExists(atPath: response.path) }
    }

    private func phase(_ id: String) { caseID = id; recordState("case-start") }

    func run(folder: URL, width: Int, height: Int, theme: String, prepareLogin: () async -> Void) async {
        guard !started else { return }
        started = true
        var error: String?
        var inputMonitor: Any?
        defer {
            if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
            let payload: [String: Any] = [
                "engine": "AppKit", "clock": "systemUptime", "markerQuantumMs": 4,
                "window": ["width": width, "height": height], "theme": theme,
                "records": records, "samples": frames, "error": error.map { $0 as Any } ?? NSNull()
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: folder.appendingPathComponent("native-trace.json"), options: .atomic)
            }
            NSApp.terminate(nil)
        }

        do {
            try await wait("login window") { view(for: "register")?.window != nil }
            guard let window = view(for: "register")?.window else { throw Failure.timeout("login window") }
            window.setContentSize(CGSize(width: width, height: height))
            window.center()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp,
                .rightMouseDown, .rightMouseUp, .keyDown]) { [weak self] event in
                guard let self, event.windowNumber == window.windowNumber else { return event }
                if event.type == .keyDown {
                    self.recordEscape(event)
                } else if let label = self.eventLabels[event.eventNumber] {
                    let trigger = event.type == .leftMouseUp || event.type == .rightMouseDown
                    self.records.append(["case": self.caseID, "id": label, "type": "input",
                                         "ms": self.relative(event.timestamp), "dispatchMs": self.elapsedMilliseconds,
                                         "trigger": trigger,
                                         "event": event.type.rawValue])
                }
                return event
            }
            let hello = ["windowID": window.windowNumber, "pid": Int(ProcessInfo.processInfo.processIdentifier)]
            try JSONSerialization.data(withJSONObject: hello).write(to: folder.appendingPathComponent("native-window.json"), options: .atomic)
            let ready = folder.appendingPathComponent("capture-ready")
            try await wait("recorder") { FileManager.default.fileExists(atPath: ready.path) }

            try await capture("auth", folder: folder)
            phase("auth-normal")
            try await click("register", label: "show-register")
            try await Task.sleep(for: .milliseconds(350))
            try await capture("register", folder: folder)
            try await click("login", label: "show-login")
            try await Task.sleep(for: .milliseconds(350))
            phase("auth-repeat")
            try await click("register", label: "repeat-register-1")
            try await Task.sleep(for: .milliseconds(90))
            try await click("login", label: "repeat-login")
            try await Task.sleep(for: .milliseconds(90))
            try await click("register", label: "repeat-register-2")
            try await Task.sleep(for: .milliseconds(350))
            try await click("login", label: "reset-login")
            try await Task.sleep(for: .milliseconds(300))

            await prepareLogin()
            try await Task.sleep(for: .milliseconds(100))
            phase("home-normal")
            try await click("submit", label: "login-submit")
            try await wait("home") { view(for: "home-chat") != nil }
            try await Task.sleep(for: .milliseconds(730))
            try await capture("home", folder: folder)
            phase("home-return")
            try await click("home-chat", label: "leave-home")
            try await wait("lobby") { view(for: "lobby-home") != nil }
            try await Task.sleep(for: .milliseconds(600))
            try await click("lobby-home", label: "return-home")
            try await wait("home return") { view(for: "home-chat") != nil }
            try await Task.sleep(for: .milliseconds(680))
            try await click("home-chat", label: "open-lobby")
            try await click("group", label: "open-group")
            try await wait("chat history") { view(for: "message") != nil && view(for: "reaction") != nil }
            try await Task.sleep(for: .milliseconds(600))

            phase("menu-normal")
            try await click("message", label: "open-menu", right: true)
            try await Task.sleep(for: .milliseconds(280))
            try await capture("menu", folder: folder)
            escape(window, label: "close-menu")
            try await Task.sleep(for: .milliseconds(260))
            phase("menu-repeat")
            try await click("message", label: "repeat-menu-1", right: true)
            try await Task.sleep(for: .milliseconds(62))
            escape(window, label: "interrupt-menu")
            try await Task.sleep(for: .milliseconds(62))
            try await click("message", label: "repeat-menu-2", right: true)
            try await Task.sleep(for: .milliseconds(260))
            escape(window, label: "reset-menu")
            try await Task.sleep(for: .milliseconds(260))

            phase("reaction-normal")
            try await click("reaction", label: "open-reaction")
            try await Task.sleep(for: .milliseconds(280))
            try await capture("reaction", folder: folder)
            escape(window, label: "close-reaction")
            try await Task.sleep(for: .milliseconds(260))
            phase("reaction-repeat")
            try await click("reaction", label: "repeat-reaction-1")
            try await Task.sleep(for: .milliseconds(62))
            escape(window, label: "interrupt-reaction")
            try await Task.sleep(for: .milliseconds(62))
            try await click("reaction", label: "repeat-reaction-2")
            try await Task.sleep(for: .milliseconds(310))
            escape(window, label: "reset-reaction")
            try await Task.sleep(for: .milliseconds(260))
            recordState("finished")
        } catch let failure {
            error = String(describing: failure)
        }
    }

    private enum Failure: Error { case timeout(String) }
}

private struct StudioTarget: NSViewRepresentable {
    let id: String
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        ConvergenceStudio.shared.register(view, id: id)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        ConvergenceStudio.shared.register(view, id: id)
    }
}

struct StudioClockMarker: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
            let tick = max(0, Int(ConvergenceStudio.shared.elapsedMilliseconds / 4))
            Canvas { context, _ in
                for index in 0..<19 {
                    let bit = index < 4 ? (0b1010 >> (3 - index)) & 1 : (tick >> (18 - index)) & 1
                    let box = CGRect(x: index * 6, y: 0, width: 6, height: 10)
                    context.fill(Path(box), with: .color(bit == 1 ? .white : .black))
                }
            }
        }
        .frame(width: 114, height: 10)
        .padding(.leading, 40).padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
#endif
