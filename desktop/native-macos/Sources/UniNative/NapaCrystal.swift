import SwiftUI
import UniGlassEngine

@MainActor
final class NapaGraphics: ObservableObject {
    static let shared = NapaGraphics()
    @Published private(set) var renderer: GlassRenderer?
    private var attempted = false

    func warmUp() async {
        guard !attempted else { return }
        attempted = true
        guard let metal = Bundle.main.url(forResource: "UniGlass", withExtension: "metal"),
              let wallpaper = Bundle.main.url(forResource: "sonoma", withExtension: "jpg") else { return }
        do {
            let resources = try await Task.detached(priority: .userInitiated) {
                try GlassRenderer.prepare(shader: metal, wallpaper: wallpaper)
            }.value
            renderer = try GlassRenderer(resources: resources)
        } catch {
            NSLog("Uni Glass Engine unavailable: %@", error.localizedDescription)
        }
    }
}

private struct NapaGlassRendererKey: EnvironmentKey {
    static let defaultValue: GlassRenderer? = nil
}

extension EnvironmentValues {
    var glassRenderer: GlassRenderer? {
        get { self[NapaGlassRendererKey.self] }
        set { self[NapaGlassRendererKey.self] = newValue }
    }
}

struct NapaCrystalSurface: View, Animatable {
    @Environment(\.napa) private var style
    @Environment(\.glassRenderer) private var renderer
    @Environment(\.napaSize) private var viewport
    var radius: CGFloat
    var optics: GlassMaterial
    var role: GlassRole = .card
    var textRect: CGRect = .zero
    var metaRect: CGRect = .zero
    var textLight: Bool = true
    var metaLight: Bool = true

    typealias Quad = AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>>

    var animatableData: AnimatablePair<Quad, Quad> {
        get {
            .init(.init(.init(optics.tint, optics.strength), .init(optics.range, optics.blur)),
                  .init(.init(optics.highlight, optics.saturation), .init(optics.dispersion, optics.thickness)))
        }
        set {
            optics.tint = newValue.first.first.first
            optics.strength = newValue.first.first.second
            optics.range = newValue.first.second.first
            optics.blur = newValue.first.second.second
            optics.highlight = newValue.second.first.first
            optics.saturation = newValue.second.first.second
            optics.dispersion = newValue.second.second.first
            optics.thickness = newValue.second.second.second
        }
    }

    var body: some View {
        if style.useOptics, let renderer {
            GeometryReader { g in
                if viewport.width > 0, viewport.height > 0 {
                    GlassSurface(renderer: renderer, frame: g.frame(in: .named("NapaStage")), viewport: viewport,
                                 radius: radius, role: role, optics: optics, quality: style.quality,
                                 dark: style.dark, textRect: textRect, metaRect: metaRect,
                                 textLight: textLight, metaLight: metaLight)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
