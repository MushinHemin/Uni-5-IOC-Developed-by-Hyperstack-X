import Foundation

public enum GlassPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case clear, frosted, liquid, deep, adaptive, solid

    public var id: Self { self }
    public var label: String {
        switch self {
        case .clear: "Clear Glass"
        case .frosted: "Frosted Glass"
        case .liquid: "Liquid Glass"
        case .deep: "Deep Glass"
        case .adaptive: "Adaptive Glass"
        case .solid: "Classic Solid"
        }
    }

    public var material: GlassMaterial {
        switch self {
        // Refraction, range and blur are measured in points, not device pixels.
        case .clear: .init(self, 0.10, 3, 16, 1.4, 0.48, 1, 0.30, 0.75)
        case .frosted: .init(self, 0.30, 3.5, 20, 14, 0.55, 0.87, 0.40, 1.05)
        case .liquid: .init(self, 0.16, 6, 22, 3, 0.62, 1, 1.4, 1)
        case .deep: .init(self, 0.31, 8, 25, 8, 0.82, 0.94, 1.8, 1.62)
        case .adaptive: .init(self, 0.25, 5, 20, 6, 0.55, 0.94, 0.85, 1.10)
        case .solid: .init(self, 1, 0, 12, 0, 0, 1, 0, 0.5)
        }
    }
}

public struct GlassMaterial: Codable, Equatable, Sendable {
    public var preset: GlassPreset
    /// Fraction of tint in the material. Zero transmits the most background.
    public var tint: Double
    public var strength: Double
    public var range: Double
    public var blur: Double
    public var highlight: Double
    public var saturation: Double
    public var dispersion: Double
    public var thickness: Double

    fileprivate init(_ preset: GlassPreset, _ tint: Double, _ strength: Double, _ range: Double, _ blur: Double,
                     _ highlight: Double, _ saturation: Double, _ dispersion: Double, _ thickness: Double) {
        self.preset = preset
        self.tint = tint
        self.strength = strength
        self.range = range
        self.blur = blur
        self.highlight = highlight
        self.saturation = saturation
        self.dispersion = dispersion
        self.thickness = thickness
    }

    public var normalized: Self {
        Self(preset, Self.clamp(tint, to: 0...1), Self.clamp(strength, to: 0...18),
             Self.clamp(range, to: 6...40), Self.clamp(blur, to: 0...30),
             Self.clamp(highlight, to: 0...1.5), Self.clamp(saturation, to: 0...1.8),
             Self.clamp(dispersion, to: 0...5), Self.clamp(thickness, to: 0.3...2))
    }

    public static func clamp(_ value: Double, to bounds: ClosedRange<Double>) -> Double {
        value.isFinite ? min(bounds.upperBound, max(bounds.lowerBound, value)) : bounds.lowerBound
    }
}

public enum GlassQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, retina, balanced, saver, classic
    public static let allCases: [Self] = [.retina, .balanced, .saver, .classic]
    public var id: Self { self }

    public var label: String {
        switch self {
        case .automatic, .balanced: "Balanced · 平衡"
        case .retina: "Ultra · 最高质量"
        case .saver: "Eco · 节能"
        case .classic: "Classic · 纯色"
        }
    }

    public func resolved(for lowPower: Bool) -> Self {
        self == .automatic ? (lowPower ? .saver : .balanced) : self
    }

    var scale: Double { self == .saver ? 0.63 : 1 }

    var kernel: Float {
        switch self {
        case .saver: 0
        case .retina: 3
        default: 2
        }
    }
}

public enum GlassRole: Float, Sendable {
    case card = 0
    case window = 1
    case login = 2
    case composer = 3
    case toolbar = 4
    case panel = 5

    var scaling: (blur: Double, strength: Double, tint: Double) {
        switch self {
        case .card: (1, 1, 0.16)
        case .window: (3.6, 0.33, 0.82)
        case .login: (3.1, 0.66, 1.15)
        case .composer: (2.1, 0.57, 1.30)
        case .toolbar: (1.6, 0.55, 1.05)
        case .panel: (3.7, 0.47, 1.53)
        }
    }
}
