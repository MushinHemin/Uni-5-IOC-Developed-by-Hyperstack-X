import AppKit
import Network
import SwiftUI
import UniNativeCore

@MainActor
final class MacConnectionWatch: ObservableObject {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.hyperstackx.uni.network-path")
    private var started = false
    private var last: Path?

    private struct Path: Equatable, Sendable {
        let status: Bool
        let interfaces: [String]
        let expensive: Bool
        let constrained: Bool

        init(_ path: NWPath) {
            status = path.status == .satisfied
            interfaces = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }.map(\.name).sorted()
            expensive = path.isExpensive
            constrained = path.isConstrained
        }
    }

    func start(for session: ChatSession) {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self, weak session] input in
            let path = Path(input)
            Task { @MainActor in
                guard let self else { return }
                let changed = self.last.map { $0.status && $0 != path } ?? false
                self.last = path
                session?.networkChanged(available: path.status, routeChanged: changed)
            }
        }
        monitor.start(queue: queue)
    }

    deinit { monitor.cancel() }
}

enum NapaServerMode: CaseIterable {
    case publicService, local

    var title: String {
        switch self {
        case .publicService: "公网服务"
        case .local: "本机服务"
        }
    }
}

struct NapaServerSwitch: View {
    @Environment(\.napa) private var style
    let mode: NapaServerMode
    let address: String
    let select: (NapaServerMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(NapaServerMode.allCases, id: \.self) { option in
                    Button { select(option) } label: {
                        Text(option.title).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(NapaButtonStyle(fill: option == mode ? .selected : .regular, height: 30))
                    .accessibilityAddTraits(option == mode ? .isSelected : [])
                }
            }
            Text(address)
                .foregroundStyle(style.secondary)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(2)
                .textSelection(.enabled)
                .accessibilityLabel("当前服务器 " + address)
        }
    }
}

struct AuroraConnectionIndicator: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 7) {
                Circle().fill(dot).frame(width: 7, height: 7)
                Text(session.connectionStatus.label).font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(style.secondary)
        }
        .buttonStyle(.plain)
        .help("打开高级网络诊断")
        .accessibilityLabel("网络状态：" + session.connectionStatus.label)
    }

    private var dot: Color {
        switch session.connectionStatus {
        case .connected: Color(hex: 0x00a46f)
        case .idle, .sleeping: style.secondary.opacity(0.66)
        case .stopped: style.danger
        default: .orange
        }
    }
}

struct AuroraNetworkPanel: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let address: String
    @NapaState private var result: EndpointDiagnostic?
    @NapaState private var checking = false
    @NapaState private var localError: String?
    @NapaState private var probe: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NapaPanelSection("当前连接") {
                Text(address).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                Text(session.connectionStatus.label).font(.system(size: 15, weight: .medium))
                if let issue = session.connectionIssue {
                    Text(issue.detail).font(.system(size: 13)).foregroundStyle(style.danger).textSelection(.enabled)
                }
                HStack {
                    Button("立即重连") {
                        if !session.reconnectNow() { diagnose() }
                    }
                    .buttonStyle(NapaButtonStyle(height: 32))
                    .disabled(session.isSigningIn || session.isSending || checking)
                    Button(checking ? "正在检查…" : "运行连接诊断", action: diagnose)
                        .buttonStyle(NapaButtonStyle(fill: .selected, height: 32))
                        .disabled(checking)
                }
            }
            if let result {
                NapaPanelSection("探测结果") {
                    if result.http != result.realtime {
                        Text(result.http).textSelection(.enabled)
                    }
                    Text(result.realtime).textSelection(.enabled)
                        .foregroundStyle(result.issue != nil ? style.danger : style.ink)
                }
            }
            if let localError { Text(localError).foregroundStyle(style.danger) }
            Text("诊断检查 HTTP / HTTPS、WebSocket 升级和实时协议握手。恢复连接后应用会重新验证同一账号，并读取原会话历史。")
                .font(.system(size: 13)).foregroundStyle(style.secondary)
        }
        .onDisappear { probe?.cancel() }
    }

    private func diagnose() {
        do {
            let endpoint = try ServerAddress(address)
            localError = nil
            result = nil
            checking = true
            probe?.cancel()
            probe = Task {
                let report = await ConnectionDiagnostics.check(endpoint)
                guard !Task.isCancelled else { return }
                result = report
                checking = false
            }
        } catch {
            localError = error.localizedDescription
        }
    }
}
