import SwiftUI

public struct UniMotion: Equatable, Sendable {
    public static let version = "2.0"

    public var speed: Double
    public var elasticity: Double
    public var reduced: Bool

    public init(speed: Double = 1, elasticity: Double = 0.5, reduced: Bool = false) {
        self.speed = speed.isFinite ? min(1.8, max(0.45, speed)) : 1
        self.elasticity = elasticity.isFinite ? min(1, max(0, elasticity)) : 0.5
        self.reduced = reduced
    }

    public var navigation: Animation? { reduced ? nil : .timingCurve(0.2, 0.78, 0.2, 1, duration: 0.52 / speed) }
    public var response: Animation? { reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.22 / speed) }
    public var press: Animation? { reduced ? nil : .timingCurve(0.2, 0.78, 0.2, 1, duration: 0.14 / speed) }
    public var material: Animation? { reduced ? nil : .timingCurve(0.2, 0.78, 0.2, 1, duration: 0.38 / speed) }
    public var spring: Animation? { reduced ? nil : .spring(response: 0.42 / speed, dampingFraction: 0.96 - elasticity * 0.36) }

    public var mediaZoom: Animation? {
        reduced ? nil : .interactiveSpring(response: 0.28 / speed, dampingFraction: 0.96 - elasticity * 0.26,
                                            blendDuration: 0.10 / speed)
    }

    public var callResponse: Animation? {
        reduced ? nil : .interactiveSpring(response: 0.32 / speed,
                                            dampingFraction: 0.96 - 0.23 * elasticity,
                                            blendDuration: 0.12 / speed)
    }

    public var callPanel: AnyTransition {
        reduced ? .identity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -12)).combined(with: .scale(scale: 0.97, anchor: .top)),
            removal: .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
    }

    public var page: AnyTransition {
        reduced ? .identity : .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.95)).combined(with: .offset(y: 25)),
            removal: .opacity.combined(with: .scale(scale: 1.045)).combined(with: .offset(y: -34)))
    }

    public var popup: AnyTransition {
        reduced ? .identity : .opacity.combined(with: .scale(scale: 0.965)).combined(with: .offset(y: -8))
    }

    public func message(own: Bool) -> AnyTransition {
        reduced ? .identity : .opacity.combined(with: .offset(x: own ? 12 : -12, y: 5))
    }
}
