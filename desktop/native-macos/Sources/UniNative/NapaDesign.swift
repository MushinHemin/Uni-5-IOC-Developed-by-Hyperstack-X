import AppKit
import SwiftUI
import UniGlassEngine
import UniMotionEngine
import UniCacheCore

// Resolve the property wrapper on SDKs that also offer a State macro.
typealias NapaState<T> = SwiftUI.State<T>

enum NapaTheme: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var name: String {
        switch self { case .light: "浅色"; case .dark: "深色"; case .system: "跟随系统" }
    }
    var scheme: ColorScheme? { self == .system ? nil : (self == .dark ? .dark : .light) }
}

struct NapaStyle {
    let dark: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let glass: Double
    var appearance: AuroraAppearance = .init()
    var lowPower = false
    var classic = false

    var useOptics: Bool { !classic && !reduceTransparency && quality != .classic && appearance.material.preset != .solid }
    var quality: GlassQuality {
        if lowPower && appearance.adjustsToLowPower && appearance.quality == .balanced { return .saver }
        return appearance.quality.resolved(for: lowPower)
    }
    var optics: GlassMaterial {
        var value = appearance.material
        value.strength *= 0.65 + 0.7 * glass
        return value
    }
    var motion: UniMotion { UniMotion(speed: appearance.speed, elasticity: appearance.elasticity, reduced: reduceMotion) }

    var ink: Color { classic ? BelugaClassic.ink : Color(hex: dark ? 0xf5f7fb : 0x1d1d1f) }
    var secondary: Color { classic ? BelugaClassic.secondary : Color(hex: dark ? 0xd9e4f6 : 0x303e52) }
    var placeholder: Color { classic ? BelugaClassic.secondary : Color(hex: dark ? 0xafbed5 : 0x43516a) }
    var blue: Color { classic ? BelugaClassic.brand : Color(hex: dark ? 0x66aaff : 0x007aff) }
    var line: Color { classic ? BelugaClassic.border : (dark ? .white.opacity(0.14) : Color(hex: 0x3c3c43).opacity(0.16)) }
    var tint: Color { classic ? BelugaClassic.surface : Color(hex: dark ? 0x141d2f : 0xebf2f9) }
    var opaque: Color { classic ? BelugaClassic.panel : Color(hex: dark ? 0x17243a : 0xf1f5fc) }
    var field: Color { classic ? BelugaClassic.panel : reduceTransparency ? opaque : (dark ? Color(hex: 0x0c1629).opacity(0.58) : tint.opacity(0.30)) }
    var danger: Color { classic ? BelugaClassic.danger : Color(hex: dark ? 0xff453a : 0xe4271c) }
    var received: Color { classic ? BelugaClassic.received : dark ? Color(hex: 0x141b2c).opacity(0.72) : .white.opacity(0.78) }
    var sent: [Color] {
        if classic { return [BelugaClassic.sent, BelugaClassic.sent] }
        return dark ? [Color(hex: 0x3976c2).opacity(0.66), Color(hex: 0x2d69b4).opacity(0.54)]
             : [Color(hex: 0xeaf4ff), Color(hex: 0xe8f2ff)]
    }
    var navigate: Animation? { motion.navigation }
    var fast: Animation? { motion.response }
    var spring: Animation? { motion.spring }
    func corner(_ radius: CGFloat) -> CGFloat { classic ? min(BelugaClassic.radius, radius) : radius }

    static let standard = NapaStyle(dark: false, reduceTransparency: false, reduceMotion: false, glass: 0.5)
}

private struct NapaStyleKey: EnvironmentKey { static let defaultValue = NapaStyle.standard }
private struct NapaSizeKey: EnvironmentKey { static let defaultValue = CGSize.zero }
extension EnvironmentValues {
    var napa: NapaStyle { get { self[NapaStyleKey.self] } set { self[NapaStyleKey.self] = newValue } }
    var napaSize: CGSize { get { self[NapaSizeKey.self] } set { self[NapaSizeKey.self] = newValue } }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: 1)
    }
}

enum NapaAssets {
    static let wallpaper = image("sonoma", extension: "jpg")
    private static let icons: [String: NSImage] = {
        let names = ["moon", "sun", "settings", "switch", "search", "bell", "back", "home", "shield",
                     "mail", "chat", "forum", "workspace", "phone", "photo", "voice", "sticker", "send"]
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in image("icon-" + name).map { (name, $0) } })
    }()

    static func icon(_ name: String) -> NSImage? { icons[name] }
    private static func image(_ name: String, extension ext: String = "png") -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { return nil }
        return NSImage(contentsOf: url)
    }
}

struct NapaIcon: View {
    let name: String
    var size: CGFloat = 16
    var body: some View {
        if let image = NapaAssets.icon(name) {
            Image(nsImage: image).renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: name).font(.system(size: size)).frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

struct NapaWallpaper: View {
    @Environment(\.napa) private var style
    let size: CGSize
    var body: some View {
        ZStack {
            style.opaque
            if let image = NapaAssets.wallpaper {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: (size.width + 56) * 1.02, height: (size.height + 56) * 1.02)
                    .accessibilityHidden(true)
                if style.dark {
                    Color(hex: 0x040c1c).opacity(0.12)
                } else {
                    LinearGradient(colors: [.clear, Color(hex: 0x030c1c).opacity(0.035)], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(false)
    }
}

private struct WallpaperSample: View {
    @Environment(\.napaSize) private var windowSize
    let blur: CGFloat
    var zoom: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let box = geometry.frame(in: .named("NapaStage"))
            if windowSize.width > 0, windowSize.height > 0 {
                NapaWallpaper(size: windowSize)
                    .offset(x: windowSize.width / 2 - box.midX, y: windowSize.height / 2 - box.midY)
                    .scaleEffect(zoom)
                    .blur(radius: blur, opaque: false)
                    .frame(width: box.width, height: box.height)
            }
        }
    }
}

enum NapaMaterial {
    case structure, homeStructure, login, composer, lens, overlay, compact, preview
}

struct NapaGlass: ViewModifier {
    @Environment(\.napa) private var style
    @Environment(\.glassRenderer) private var renderer
    let radius: CGFloat
    let role: NapaMaterial

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.corner(radius), style: .continuous)
        content
            .background {
                background
                    .clipShape(shape)
                    .shadow(color: shadow, radius: role == .compact ? 3 : 19, x: 0, y: 8)
            }
            .overlay {
                shape.strokeBorder(border, lineWidth: role == .compact ? 1 : 1.45)
                    .allowsHitTesting(false)
            }
    }

    private var shadow: Color {
        style.reduceTransparency || role == .homeStructure ? .clear : .black.opacity(style.dark ? 0.22 : 0.12)
    }

    private var border: LinearGradient {
        if style.reduceTransparency || role == .homeStructure {
            return LinearGradient(colors: [style.line, style.line], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return LinearGradient(
            stops: [.init(color: .white.opacity(style.dark ? 0.58 : 0.82), location: 0),
                    .init(color: .white.opacity(style.dark ? 0.30 : 0.55), location: 0.35),
                    .init(color: style.dark ? .black.opacity(0.54) : Color(hex: 0x273957).opacity(0.31), location: 0.72),
                    .init(color: .white.opacity(style.dark ? 0.28 : 0.56), location: 1)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    private var background: some View {
        if style.classic {
            role == .compact || role == .composer ? BelugaClassic.surface : BelugaClassic.panel
        } else if !style.useOptics {
            style.opaque
        } else {
            switch role {
            case .homeStructure:
                style.tint.opacity(0.055)
            case .compact:
                if radius == 22, renderer != nil { glassSurface(.toolbar) }
                else { compactSurface }
            case .overlay:
                if renderer != nil {
                    glassSurface(.panel).overlay(style.tint.opacity(style.dark ? 0.50 : 0.42))
                } else {
                    Rectangle().fill(.regularMaterial).overlay(style.tint.opacity(style.dark ? 0.68 : 0.54))
                }
            case .lens:
                if renderer == nil { lensFallback }
            case .preview:
                if renderer != nil { glassSurface(.login) }
                else { Rectangle().fill(.regularMaterial) }
            case .login where renderer != nil:
                glassSurface(.login)
            case .composer where renderer != nil:
                glassSurface(.composer)
            case .structure where renderer != nil:
                glassSurface(.window)
            case .login:
                ZStack {
                    Rectangle().fill(.ultraThinMaterial).opacity(0.36)
                    shapeTint(style.dark ? 0.58 + style.glass * 0.22 : 0.10 + style.glass * 0.25)
                    RoundedRectangle(cornerRadius: radius - 7).inset(by: 8)
                        .stroke(style.dark ? Color.black.opacity(0.40) : .white.opacity(0.32), lineWidth: 8)
                        .blur(radius: 8)
                }
            case .composer:
                ZStack {
                    Rectangle().fill(.ultraThinMaterial).opacity(0.34)
                    shapeTint(style.dark ? 0.56 : 0.28 + style.glass * 0.15)
                    RoundedRectangle(cornerRadius: radius - 4).inset(by: 4)
                        .stroke(.white.opacity(0.32), lineWidth: 5).blur(radius: 3)
                }
            case .structure:
                ZStack {
                    WallpaperSample(blur: 8 + style.glass * 11)
                    WallpaperSample(blur: 4).opacity(0.18)
                    shapeTint(style.dark ? 0.43 : 0.13 + style.glass * 0.18)
                }
            }
        }
    }

    private func glassSurface(_ role: GlassRole) -> some View {
        NapaCrystalSurface(radius: radius, optics: style.optics, role: role)
            .animation(style.motion.material, value: style.optics)
    }

    private var lensFallback: some View {
        ZStack {
            WallpaperSample(blur: 1, zoom: 1.035)
            WallpaperSample(blur: 5 + style.glass * 4)
                .mask(RoundedRectangle(cornerRadius: radius - 4).inset(by: 7).blur(radius: 3))
            RoundedRectangle(cornerRadius: radius - 10).inset(by: 8)
                .stroke(Color.black.opacity(0.22), lineWidth: 9)
                .blur(radius: 5)
            shapeTint(0.06)
        }
    }

    private func shapeTint(_ opacity: Double) -> some View {
        LinearGradient(colors: [style.tint.opacity(opacity * 0.86), style.tint.opacity(opacity)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder
    private var compactSurface: some View {
        let tint = shapeTint(style.dark ? 0.55 : 0.28)
        if #available(macOS 26, *), radius == 22 {
            tint.glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            tint
        }
    }
}

extension View {
    func napaGlass(_ role: NapaMaterial, radius: CGFloat) -> some View {
        modifier(NapaGlass(radius: radius, role: role))
    }

    func napaField(radius: CGFloat, focused: Bool = false) -> some View {
        modifier(NapaFieldStyle(radius: radius, focused: focused))
    }
}

private struct NapaFieldStyle: ViewModifier {
    @Environment(\.napa) private var style
    let radius: CGFloat
    let focused: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.corner(radius))
        content
            .background(focused ? style.dark ? Color(hex: 0x121d2e) : Color(hex: 0xf6f6f7) : style.field, in: shape)
            .overlay(shape.strokeBorder(focused ? style.blue : style.line, lineWidth: focused ? 1.35 : 1).allowsHitTesting(false))
            .shadow(color: focused ? style.blue.opacity(0.32) : .white.opacity(style.dark ? 0.06 : 0.23),
                    radius: focused ? 3 : 1, y: focused ? 0 : 1)
    }
}

struct NapaButtonStyle: ButtonStyle {
    enum Fill { case regular, primary, selected, bare }
    @Environment(\.napa) private var style
    @Environment(\.isEnabled) private var enabled
    @NapaState private var hover = false
    var fill: Fill = .regular
    var height: CGFloat = 36
    var radius: CGFloat = 18
    var padding: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: style.corner(radius))
        configuration.label
            .font(.system(size: 16, weight: fill == .primary || fill == .selected ? .bold : .semibold))
            .foregroundStyle(fill == .primary ? (style.dark ? Color(hex: 0x061b38) : .white) : fill == .selected ? .white : style.ink)
            .padding(.horizontal, padding)
            .frame(minHeight: height)
            .contentShape(shape)
            .background {
                if style.classic {
                    shape.fill(fill == .primary || fill == .selected ? BelugaClassic.brand :
                        fill == .bare && !hover ? .clear : BelugaClassic.surface)
                } else {
                    modernFill(shape)
                }
            }
            .overlay(shape.strokeBorder(fill == .bare ? .clear : fill == .selected ? style.blue :
                                            style.classic ? style.line : .white.opacity(style.dark ? 0.22 : 0.57),
                                        lineWidth: 1).allowsHitTesting(false))
            .opacity(enabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed && !style.reduceMotion ? 0.976 : 1)
            .onHover { hover = $0 }
            .animation(style.fast, value: hover)
            .animation(style.motion.press, value: configuration.isPressed)
    }

    @ViewBuilder
    private func modernFill(_ shape: RoundedRectangle) -> some View {
                switch fill {
                case .primary:
                    ZStack {
                        LinearGradient(colors: style.dark ? [Color(hex: 0x90caff), Color(hex: 0x408ef4)] :
                                        [Color(hex: 0x60baff), Color(hex: 0x0784ff), Color(hex: 0x0067df)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        RadialGradient(colors: [Color(hex: 0xa999ff).opacity(0.54), .clear],
                                       center: .topLeading, startRadius: 0, endRadius: 128)
                    }
                    .clipShape(shape)
                case .selected:
                    shape.fill(style.blue)
                case .regular:
                    shape.fill(style.reduceTransparency ? style.opaque : style.tint.opacity(hover ? 0.40 : 0.21))
                case .bare:
                    shape.fill(style.tint.opacity(hover ? 0.31 : 0))
                }
    }
}

struct NapaIconButton: View {
    let icon: String
    let title: String
    var showTitle = false
    var bare = false
    var badge = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                NapaIcon(name: icon)
                if showTitle { Text(title).lineLimit(1).fixedSize() }
            }
        }
        .buttonStyle(NapaButtonStyle(fill: bare ? .bare : .regular, padding: showTitle ? 12 : 11))
        .help(title)
        .accessibilityLabel(title)
        .overlay(alignment: .topTrailing) {
            if badge > 0 {
                NapaBadge(text: badge > 99 ? "99+" : String(badge), color: Color(hex: 0xff3b30))
                    .offset(x: 4, y: -5).allowsHitTesting(false)
            }
        }
    }
}

struct NapaBadge: View {
    let text: String
    var color = Color(hex: 0x007aff)
    var body: some View {
        Text(text).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
            .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
            .background(color, in: Capsule())
    }
}

struct NapaFooter: View {
    @Environment(\.napa) private var style
    var inside = true
    var body: some View {
        VStack(spacing: 3) {
            Text("©2026 Hyperstack X Copyright all rights reserved.")
            Text("Developed by Hyperstack X")
        }
        .font(.system(size: 11))
        .foregroundStyle(style.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(inside ? style.tint.opacity(0.10) : .clear)
    }
}

struct NapaRule: View {
    @Environment(\.napa) private var style
    var body: some View { Rectangle().fill(style.line).frame(height: 1) }
}

struct NapaAvatar: View {
    @Environment(\.napaCacheScope) private var scope
    @Environment(\.displayScale) private var scale
    @NapaState private var image: NSImage?
    let value: String?
    let name: String
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.25).fill(Color(hex: 0x3b82f6))
            if let image = image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Text(value.flatMap { $0.count == 1 ? $0 : nil } ?? String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.33, weight: .heavy)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25))
        .accessibilityHidden(true)
        .task(id: Key(scope: scope, source: value, pixels: Int(size * scale))) {
            image = nil
            guard let scope, let value, value.hasPrefix("data:image/") else { return }
            let decoded = await ImageResources.shared.avatar(scope: scope, dataURI: value, pixels: Int(size * scale))
            if !Task.isCancelled { image = decoded.map(NSImage.preview) }
        }
    }

    private struct Key: Equatable {
        let scope: String?
        let source: String?
        let pixels: Int
    }
}
