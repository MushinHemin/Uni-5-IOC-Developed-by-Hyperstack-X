import SwiftUI
import UniGlassEngine

struct AuroraAppearance: Codable, Equatable {
    var material = GlassPreset.liquid.material
    var quality: GlassQuality = .balanced
    var lowPowerOverride: Bool? = true
    var adjustsToLowPower: Bool { lowPowerOverride ?? (quality == .automatic) }
    var speed = 1.0
    var elasticity = 0.5

    static func decode(_ data: Data) -> Self {
        guard var result = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        result.material = result.material.normalized
        result.speed = GlassMaterial.clamp(result.speed, to: 0.45...1.8)
        result.elasticity = GlassMaterial.clamp(result.elasticity, to: 0...1)
        return result
    }
}

struct AuroraAppearancePanel: View {
    @Environment(\.napa) private var style
    @Binding var appearance: AuroraAppearance

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 5) {
                Text("Uni Glass Engine \(GlassRenderer.version)").font(.system(size: 20, weight: .semibold))
                Text("Powered by Metal")
                Text("Developed by Hyperstack X")
            }
            .foregroundStyle(style.ink)
            .frame(maxWidth: .infinity, minHeight: 111)
            .napaGlass(.preview, radius: 24)
            NapaPanelSection("材质") {
                Picker("预设", selection: Binding(get: { appearance.material.preset },
                                                 set: { appearance.material = $0.material })) {
                    ForEach(GlassPreset.allCases) { Text($0.label).tag($0) }
                }
                Picker("渲染质量", selection: Binding(
                    get: { appearance.quality == .automatic ? .balanced : appearance.quality },
                    set: { appearance.quality = $0 }
                )) {
                    ForEach(GlassQuality.allCases) { Text($0.label).tag($0) }
                }
                Toggle("系统低电量时将 Balanced 暂切至 Eco", isOn: Binding(
                    get: { appearance.adjustsToLowPower }, set: { appearance.lowPowerOverride = $0 }
                ))
                slider("玻璃透明度", value: Binding(get: { 1 - appearance.material.tint },
                                              set: { appearance.material.tint = 1 - $0 }), in: 0...1, unit: "%", scale: 100)
                slider("折射强度", value: $appearance.material.strength, in: 0...18, unit: " pt")
                slider("折射范围", value: $appearance.material.range, in: 6...40, unit: " pt")
                slider("高斯模糊半径", value: $appearance.material.blur, in: 0...30, unit: " pt")
                slider("边缘高光", value: $appearance.material.highlight, in: 0...1.5, unit: "%", scale: 100)
                slider("背景饱和度", value: $appearance.material.saturation, in: 0...1.8, unit: "%", scale: 100)
                slider("色散", value: $appearance.material.dispersion, in: 0...5, unit: " pt")
                slider("玻璃厚度", value: $appearance.material.thickness, in: 0.3...2, unit: "×")
            }
            NapaPanelSection("动效") {
                slider("动画速度", value: $appearance.speed, in: 0.45...1.8, unit: "×")
                slider("动画弹性", value: $appearance.elasticity, in: 0...1, unit: "%", scale: 100)
                Button("恢复引擎默认设置") { appearance = AuroraAppearance() }.buttonStyle(NapaButtonStyle(height: 33))
            }
        }
    }

    private func slider(_ label: String, value: Binding<Double>, in bounds: ClosedRange<Double>,
                        unit: String, scale: Double = 1) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 106, alignment: .leading)
            Slider(value: value, in: bounds).accessibilityLabel(label)
            Text((value.wrappedValue * scale).formatted(.number.precision(.fractionLength(scale == 100 ? 0 : 1))) + unit)
                .monospacedDigit().frame(width: 62, alignment: .trailing)
        }
        .font(.system(size: 13))
    }
}
