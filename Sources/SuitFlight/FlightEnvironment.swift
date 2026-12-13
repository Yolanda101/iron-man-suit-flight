import Foundation
import simd

struct PoweredSuitSurface {
    enum Medium { case land, water, structure }

    let height: Float
    let velocity: Vec
    let medium: Medium
}

struct JarvisFlightIntent: Codable {
    let velocity: Vec
    var lookDirection: Vec?
    var landing = false
    var coasting = false
}

enum PoweredSuitLanding {
    static func accepts(relativeVelocity: Vec, upright: Float) -> Bool {
        relativeVelocity.y >= -6 && hypot(relativeVelocity.x, relativeVelocity.z) < 7 && upright > 0.75
    }

    static func deckWeight(surface: PoweredSuitSurface, altitude: Float) -> Float {
        surface.medium == .structure ? 1 - fade(24, 65, altitude-surface.height) : 0
    }

    static func approachVelocity(height: Float?, relativeVelocity: Vec, surfaceVelocity: Vec) -> Vec {
        guard let height else { return surfaceVelocity - worldUp*5 }
        let horizontal = hypot(relativeVelocity.x, relativeVelocity.z)
        let brakingHeight = max(7, 4 + horizontal*0.12 + horizontal*horizontal*0.0015)
        let brakeFirst = fade(6, 24, horizontal) * (1 - fade(0.6, brakingHeight, height))
        let descent = (0.75 + 4.25*fade(0.30,18,height) + 17*fade(65,165,height)) * (1 - brakeFirst)
        return surfaceVelocity - worldUp*descent
    }

    static func preparation(height: Float, relativeVelocity: Vec, landingRequested: Bool) -> Float {
        let horizontal = hypot(relativeVelocity.x, relativeVelocity.z)
        if landingRequested {
            return (1 - fade(1.2, 23, height)) * (1 - fade(9, 42, horizontal))
        }
        return (1 - fade(0.20, 2.9, height)) * (1 - fade(6, 19, horizontal))
            * fade(0.25, 1.7, -relativeVelocity.y)
    }
}
