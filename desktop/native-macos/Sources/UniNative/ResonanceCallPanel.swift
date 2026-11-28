import SwiftUI
import UniCallNative

struct ResonanceCallPanel: View {
    @Environment(\.napa) private var style
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var call: UniCallController
    @ObservedObject private var telemetry: CallTelemetry
    let view: CallPresentation
    var separateWindow = false
    @NapaState private var showsDevices = false

    init(call: UniCallController, view: CallPresentation, separateWindow: Bool = false) {
        self.call = call
        self.telemetry = call.telemetry
        self.view = view
        self.separateWindow = separateWindow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                avatar
                VStack(alignment: .leading, spacing: 4) {
                    Text(view.peer.displayName).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text(status).font(.system(size: 13)).foregroundStyle(style.secondary)
                }
                Spacer(minLength: 8)
                if !separateWindow {
                    Button { openWindow(id: "uni-call") } label: { Image(systemName: "macwindow") }
                        .buttonStyle(.plain).accessibilityLabel("打开独立通话窗口").help("打开独立通话窗口")
                }
                if let start = view.startedAt, view.phase != .ended {
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        let length = max(0, Int(context.date.timeIntervalSince(start)))
                        Text(String(format: "%02d:%02d", length / 60, length % 60))
                            .monospacedDigit().accessibilityLabel("通话时长")
                    }
                }
            }
            if let notice = view.notice {
                Text(notice).font(.system(size: 12)).foregroundStyle(style.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let rtt = telemetry.sample?.secondsRoundTrip, view.phase == .connected {
                Label("往返延迟 \(Int(rtt * 1_000)) ms", systemImage: "waveform.path")
                    .font(.system(size: 12)).foregroundStyle(style.secondary)
            }
            if view.phase != .ended {
                HStack(spacing: 8) {
                    if view.phase == .incoming {
                        Button("拒绝", action: call.end).buttonStyle(NapaButtonStyle(height: 32))
                        Button("接听", action: call.accept)
                            .buttonStyle(NapaButtonStyle(fill: .primary, height: 32)).disabled(view.busy)
                    } else if view.phase != .ending {
                        if view.phase == .connected {
                            Button("设备") {
                                if !showsDevices { call.refreshAudioRoutes() }
                                showsDevices.toggle()
                            }.buttonStyle(NapaButtonStyle(height: 32))
                        }
                        if view.phase == .connected || view.phase == .reconnecting {
                            Button(view.muted ? "取消静音" : "静音", action: call.toggleMute)
                                .buttonStyle(NapaButtonStyle(height: 32))
                        }
                        Button(view.phase == .outgoing || view.phase == .permission ? "取消呼叫" : "挂断", action: call.end)
                            .buttonStyle(NapaButtonStyle(height: 32))
                    }
                }
            }
            if showsDevices && view.phase == .connected {
                VStack(alignment: .leading, spacing: 5) {
                    routeMenu("麦克风", routes: call.inputs, input: true)
                    routeMenu("输出", routes: call.outputs, input: false)
                }
            }
        }
        .padding(16).frame(width: 310, alignment: .leading)
        .napaGlass(.overlay, radius: 25)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Uni Call")
        .animation(style.motion.callResponse, value: view.phase)
    }

    private func routeMenu(_ title: String, routes: [CallAudioRoute], input: Bool) -> some View {
        Menu(title + " · " + (routes.first(where: \.isSelected)?.name ?? "系统默认")) {
            ForEach(routes) { route in
                Button {
                    call.chooseAudioRoute(route.id, input: input)
                } label: {
                    if route.isSelected { Label(route.name, systemImage: "checkmark") }
                    else { Text(route.name) }
                }
            }
        }
        .menuStyle(.borderlessButton)
        .disabled(routes.isEmpty)
    }

    private var avatar: some View {
        let level = view.muted ? 0 : min(1, max(0, telemetry.sample?.audioLevel ?? 0))
        return ZStack {
            if !style.reduceMotion && level > 0.018 {
                Circle().strokeBorder(style.blue.opacity(0.7), lineWidth: 2)
                    .frame(width: 46, height: 46)
                    .scaleEffect(1 + sqrt(level) * 0.38)
                    .animation(style.motion.response, value: level)
                    .accessibilityHidden(true)
            }
            NapaAvatar(value: view.peer.avatar, name: view.peer.displayName, size: 41)
                .clipShape(Circle())
        }
        .frame(width: 51, height: 51)
    }

    private var status: String {
        switch view.phase {
        case .permission: "等待麦克风权限"
        case .incoming: "Uni Call 语音来电"
        case .outgoing: "正在呼叫"
        case .connecting: "正在连接媒体"
        case .connected: view.muted ? "通话中 · 已静音" : "通话中"
        case .reconnecting: "正在恢复通话"
        case .ending: "正在结束通话"
        case .ended: "通话结束"
        }
    }
}


struct StandaloneResonanceCall: View {
    @StateObject private var graphics = NapaGraphics.shared
    @ObservedObject var call: UniCallController
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var systemTransparency
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @AppStorage("napa-theme") private var theme: NapaTheme = .system
    @AppStorage("uni-resonance-classic") private var classic = false
    @AppStorage("napa-glass") private var glass = 0.5
    @AppStorage("napa-reduce-transparency") private var transparency = false
    @AppStorage("napa-reduce-motion") private var reducedMotion = false
    @AppStorage("aurora-appearance-v1") private var preferences = Data()

    private var style: NapaStyle {
        NapaStyle(dark: !classic && (theme.scheme ?? scheme) == .dark,
                  reduceTransparency: classic || transparency || systemTransparency,
                  reduceMotion: reducedMotion || systemMotion, glass: glass,
                  appearance: AuroraAppearance.decode(preferences),
                  lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, classic: classic)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if classic { BelugaBackdrop() } else { NapaWallpaper(size: proxy.size) }
                if let presentation = call.presentation {
                    ResonanceCallPanel(call: call, view: presentation, separateWindow: true)
                        .transition(style.motion.callPanel)
                } else {
                    Text("没有正在进行的通话").padding(15).napaGlass(.overlay, radius: 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: "NapaStage")
            .environment(\.napaSize, proxy.size)
        }
        .frame(minWidth: 360, minHeight: 260)
        .environment(\.napa, style)
        .environment(\.glassRenderer, graphics.renderer)
        .task(id: style.useOptics) { if style.useOptics { await graphics.warmUp() } }
        .foregroundStyle(style.ink)
        .preferredColorScheme(classic ? .light : theme.scheme)
    }
}
