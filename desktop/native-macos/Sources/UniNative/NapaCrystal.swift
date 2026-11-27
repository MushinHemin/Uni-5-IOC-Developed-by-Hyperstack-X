import SwiftUI
import UniGlassEngine

@MainActor
enum NapaGraphics {
    static let renderer: GlassRenderer? = {
        guard let metal = Bundle.main.url(forResource: "UniGlass", withExtension: "metal"),
              let wallpaper = Bundle.main.url(forResource: "sonoma", withExtension: "jpg") else { return nil }
        do { return try GlassRenderer(shader: metal, wallpaper: wallpaper) }
        catch {
            NSLog("Uni Glass Engine unavailable: %@", error.localizedDescription)
            return nil
        }
    }()
}

struct NapaCrystalSurface: View, Animatable {
    @Environment(\.napa) private var style
    @Environment(\.napaSize) private var viewport
    var radius: CGFloat
    var optics: GlassMaterial
    var role: GlassRole = .card
    var textRect: CGRect = .zero
    var metaRect: CGRect = .zero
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
        if style.useOptics, let renderer = NapaGraphics.renderer {
            GeometryReader { g in
                if viewport.width > 0, viewport.height > 0 {
                    GlassSurface(renderer: renderer, frame: g.frame(in: .named("NapaStage")), viewport: viewport,
                                 radius: radius, role: role, optics: optics, quality: style.quality,
                                 dark: style.dark, textRect: textRect, metaRect: metaRect, metaLight: metaLight)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
