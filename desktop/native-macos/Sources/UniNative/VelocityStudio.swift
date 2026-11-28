import AppKit
import Darwin
import SwiftUI
import UniCacheCore
import UniGlassEngine
import UniMotionEngine
import UniNativeCore

@MainActor
final class VelocityMemoryPressure {
    static let shared = VelocityMemoryPressure()
    private var source: DispatchSourceMemoryPressure?
    private(set) var label = "尚未收到系统事件"

    func start() {
        guard source == nil else { return }
        let monitor = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        monitor.setEventHandler { [weak self] in
            guard let self, let event = source?.data else { return }
            label = event.contains(.critical) ? "严重" : event.contains(.warning) ? "警告" : "正常"
            if event.contains(.warning) || event.contains(.critical) {
                Task { await ImageResources.shared.releaseMemory() }
            }
        }
        source = monitor
        monitor.resume()
    }
}

struct VelocityStudio: View {
    @Environment(\.napa) private var style
    @Environment(\.glassRenderer) private var renderer
    @Environment(\.napaCacheScope) private var scope
    @ObservedObject var session: ChatSession
    @Binding var appearance: AuroraAppearance
    @NapaState private var enabled = false
    @NapaState private var display = DisplayIntervals()
    @NapaState private var result: [Row] = []
    @NapaState private var notice: String?

    private struct Row: Identifiable {
        let name: String
        let value: String
        var id: String { name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("启用实时诊断", isOn: $enabled)
            if enabled {
                NapaPanelSection("运行指标") {
                    if result.isEmpty { Text("正在采集首个样本…") }
                    ForEach(result) { row in
                        HStack {
                            Text(row.name)
                            Spacer()
                            Text(row.value).monospacedDigit().textSelection(.enabled)
                        }
                        .font(.system(size: 13))
                    }
                }
                DisplayIntervalProbe(display).frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true)
            }
            Text("显示回调间隔反映回调调度，GPU 利用率及功耗在本工作台不可用。")
                .font(.system(size: 12)).foregroundStyle(style.secondary)
            Button("导出当前诊断", action: export).buttonStyle(NapaButtonStyle(height: 30)).disabled(!enabled || result.isEmpty)
            Button("清除当前账号的图片缓存") {
                Task {
                    if let scope { await ImageResources.shared.clear(scope: scope) }
                    else { await ImageResources.shared.releaseMemory() }
                    notice = "缓存已清除。"
                }
            }.buttonStyle(NapaButtonStyle(height: 30))
            Button("恢复默认性能配置") { appearance = AuroraAppearance() }.buttonStyle(NapaButtonStyle(height: 30))
            if let notice { Text(notice).font(.system(size: 12)) }
        }
        .task(id: enabled) {
            result = []
            display.reset()
            guard enabled else { return }
            var previous = Self.processUsage()
            var started = ContinuousClock.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let current = Self.processUsage()
                let elapsed = started.duration(to: .now).components
                let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                let stats = await ImageResources.shared.statistics()
                guard !Task.isCancelled else { return }
                let cpu: String
                if let previous, let current, seconds > 0, current.cpu >= previous.cpu {
                    cpu = String(format: "%.2f%% / 单核", Double(current.cpu - previous.cpu) / 1e9 / seconds * 100)
                } else { cpu = "不可用" }
                let frame = display.summary()
                result = [
                    Row(name: "CPU", value: cpu),
                    Row(name: "物理内存", value: current.map { Self.mib($0.footprint) } ?? "不可用"),
                    Row(name: "显示回调", value: frame.map { String(format: "%.1f 次/秒 (%d)", $0.callbacksPerSecond, $0.sampleCount) } ?? "样本不足"),
                    Row(name: "回调间隔 P95 / P99", value: frame.map { String(format: "%.2f / %.2f ms", $0.p95Millis, $0.p99Millis) } ?? "样本不足"),
                    Row(name: "延迟回调比例", value: frame.map { String(format: "%.1f%%", $0.lateFraction * 100) } ?? "样本不足"),
                    Row(name: "活跃 Metal 批次", value: renderer.map { String($0.activeBatches) } ?? "无"),
                    Row(name: "图片缓存 · 内存", value: "\(Self.mib(UInt64(stats.memoryBytes))) · \(stats.memoryEntries) 项"),
                    Row(name: "图片缓存 · 磁盘", value: Self.mib(UInt64(stats.diskBytes))),
                    Row(name: "图片缓存命中 / 未命中", value: "\(stats.hits) / \(stats.misses)"),
                    Row(name: "已加载消息", value: String(session.messages.count)),
                    Row(name: "网络", value: session.connectionStatus.label),
                    Row(name: "进程内重连次数", value: String(session.reconnectCount)),
                    Row(name: "渲染", value: style.useOptics ? style.quality.label : "Classic · 纯色"),
                    Row(name: "内存压力", value: VelocityMemoryPressure.shared.label)
                ]
                previous = current
                started = .now
            }
        }
    }

    private static func mib(_ bytes: UInt64) -> String { String(format: "%.2f MiB", Double(bytes) / 1_048_576) }

    private static func processUsage() -> (cpu: UInt64, footprint: UInt64)? {
        var sample = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &sample) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? (sample.ri_user_time + sample.ri_system_time, sample.ri_phys_footprint) : nil
    }

    private func export() {
        let output = result.map { "\($0.name)  \($0.value)" }.joined(separator: "\n")
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Uni Velocity 诊断.txt"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try output.write(to: url, atomically: true, encoding: .utf8) }
            catch { notice = "无法保存诊断报告。" }
        }
    }
}
