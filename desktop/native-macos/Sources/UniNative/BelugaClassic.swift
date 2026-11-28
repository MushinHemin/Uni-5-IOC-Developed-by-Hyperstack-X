import SwiftUI

// The original Beluga Chat HTML draws its brand mark as the letter “B” and
// declares these colors as CSS variables. See docs/RESONANCE.md for provenance.
enum BelugaClassic {
    static let background = Color(hex: 0xf4f6f1)
    static let panel = Color(hex: 0xffffff)
    static let sidebar = Color(hex: 0xfbfcf9)
    static let surface = Color(hex: 0xedf5f2)
    static let ink = Color(hex: 0x1d2428)
    static let secondary = Color(hex: 0x66737a)
    static let border = Color(hex: 0xdbe2df)
    static let brand = Color(hex: 0x087f8c)
    static let sent = Color(hex: 0xd9f3ee)
    static let received = Color(hex: 0xfff7e2)
    static let accent = Color(hex: 0xd86445)
    static let danger = Color(hex: 0xb42318)
    static let radius: CGFloat = 8
    static let sidebarWidth: CGFloat = 280
}

struct BelugaBackdrop: View {
    var body: some View {
        ZStack {
            BelugaClassic.background
            LinearGradient(stops: [.init(color: BelugaClassic.brand.opacity(0.12), location: 0),
                                   .init(color: .clear, location: 0.35)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(stops: [.init(color: BelugaClassic.accent.opacity(0.12), location: 0),
                                   .init(color: .clear, location: 0.30)],
                           startPoint: .bottomTrailing, endPoint: .topLeading)
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }
}
