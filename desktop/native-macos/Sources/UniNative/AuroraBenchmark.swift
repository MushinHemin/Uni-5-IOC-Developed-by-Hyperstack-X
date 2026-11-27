#if UNI_AURORA_BENCH
import AppKit
import QuartzCore
import SwiftUI
import UniGlassEngine
import UniNativeCore

extension Notification.Name {
    static let auroraBenchScroll = Notification.Name("com.hyperstackx.uni.bench-scroll")
}

@MainActor
enum AuroraBenchmark {
    static var requested: Bool { ProcessInfo.processInfo.environment["UNI_BENCH_ORIGIN"] != nil }

    static func run(session: ChatSession, navigate: (NapaPage) -> Void, selectQuality: (GlassQuality) -> Void) async {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["UNI_BENCH_ORIGIN"], let endpoint = try? ServerAddress(address),
              endpoint.isLoopback, endpoint.url.scheme == "http" else { return }
        let seconds = max(30, Int(env["UNI_BENCH_SECONDS"] ?? "") ?? 1800)
        let clock = ContinuousClock()
        let began = clock.now
        let finish = began.advanced(by: .seconds(seconds))
        var failure = 0
        var cycles = 0
        var messages = 0
        var reauths = 0

        func log(_ event: String, _ values: [String: Any] = [:]) {
            var row = values
            row["event"] = event
            row["seconds"] = millis(began.duration(to: clock.now)) / 1000
            if let data = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) {
                print(String(decoding: data, as: UTF8.self))
                fflush(stdout)
            }
        }

        NapaGraphics.renderer?.recordsTiming = true
        log("start", ["duration": seconds, "metal": NapaGraphics.renderer != nil])
        session.logIn(address: address, account: "native_alpha", password: "Local-Fixture-Password", remember: false)
        guard await expect({ session.user != nil && session.targets.contains { $0.serverID == "club-91" } }) else {
            log("fatal", ["reason": session.signInNotice ?? session.connectionStatus.label])
            exit(2)
        }
        log("home-ready")
        try? await Task.sleep(for: .seconds(15))
        log("idle-finished")

        while clock.now < finish && !Task.isCancelled {
            let qualities: [GlassQuality] = [.retina, .balanced, .saver]
            let quality = qualities[cycles % qualities.count]
            selectQuality(quality)
            navigate(.home)
            try? await Task.sleep(for: .milliseconds(650))
            let metal = NapaGraphics.renderer?.takeTimings() ?? []
            log("glass", ["quality": quality.rawValue, "gpuMs": metal.map(\.millisecond),
                          "surfaces": metal.map(\.surfaces), "pixels": metal.map(\.pixels)])
            navigate(.lobby)
            try? await Task.sleep(for: .milliseconds(620))
            let warmStart = clock.now
            let peer = cycles.isMultiple(of: 3) ? session.targets.first { $0.kind == .person && $0.title == "Beta Aurora" } : nil
            if let target = peer ?? session.targets.first(where: { $0.serverID == "club-91" }) {
                session.open(target)
                if await expect({ session.room != nil && session.messages.count >= 150 }) {
                    log("history", ["ms": millis(warmStart.duration(to: clock.now)), "messages": session.messages.count,
                                    "type": session.room?.type ?? ""])
                } else {
                    failure += 1
                    log("failure", ["stage": "history"])
                }
            }
            if session.room != nil {
                for index in 0..<4 {
                    NotificationCenter.default.post(name: .auroraBenchScroll, object: index.isMultiple(of: 2))
                    try? await Task.sleep(for: .milliseconds(420))
                }
                if cycles.isMultiple(of: 4) && session.canLoadOlder {
                    let oldCount = session.messages.count
                    session.loadOlder()
                    if await expect({ !session.isLoadingOlder && session.messages.count > oldCount }) {
                        log("pagination", ["before": oldCount, "after": session.messages.count])
                    } else {
                        failure += 1
                        log("failure", ["stage": "pagination"])
                    }
                    NotificationCenter.default.post(name: .auroraBenchScroll, object: true)
                    try? await Task.sleep(for: .milliseconds(420))
                }
                var result: ChatSession.SendResult?
                let content = "Aurora native stability \(cycles + 1) ✨"
                session.send(content) { result = $0 }
                if await expect({ result != nil && session.messages.contains { $0.text == content } }),
                   case .confirmed? = result {
                    messages += 1
                } else {
                    failure += 1
                    log("failure", ["stage": "send"])
                }
                if cycles % 10 == 4 {
                    let roomID = session.room?.id
                    session.willSleep()
                    try? await Task.sleep(for: .milliseconds(700))
                    session.didWake()
                    if await expect({ session.room?.id == roomID && roomID != nil && session.user != nil }) {
                        reauths += 1
                        log("restored", ["type": session.room?.type ?? ""])
                    } else {
                        failure += 1
                        log("failure", ["stage": "reauth"])
                    }
                }
                session.leave()
            }
            cycles += 1
            log("cycle", ["count": cycles, "acknowledged": messages, "failures": failure, "restored": reauths])
            try? await Task.sleep(for: .seconds(5))
        }
        log("finish", ["cycles": cycles, "acknowledged": messages, "failures": failure, "restored": reauths])
        session.logOut()
        exit(failure == 0 ? 0 : 1)
    }

    private static func millis(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    private static func expect(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<240 {
            if Task.isCancelled { return false }
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return predicate()
    }
}
#endif
