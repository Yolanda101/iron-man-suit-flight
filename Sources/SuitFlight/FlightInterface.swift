import Foundation
import simd

/// Pilot axes are signed, dimensionless values. A positive turn goes right.
public struct PilotInput {
    public var forward, lift, turn, roll, strafe: Float
    public var brake, landing, boost, assisted: Bool

    public init(forward: Float = 0, lift: Float = 0, turn: Float = 0, roll: Float = 0,
                strafe: Float = 0, brake: Bool = false, landing: Bool = false,
                boost: Bool = false, assisted: Bool = true) {
        self.forward = forward
        self.lift = lift
        self.turn = turn
        self.roll = roll
        self.strafe = strafe
        self.brake = brake
        self.landing = landing
        self.boost = boost
        self.assisted = assisted
    }

    var filtered: Self {
        func axis(_ x: Float) -> Float { x.isFinite ? limit(x, -1, 1) : 0 }
        return Self(forward: axis(forward), lift: axis(lift), turn: axis(turn),
                    roll: axis(roll), strafe: axis(strafe), brake: brake,
                    landing: landing, boost: boost, assisted: assisted)
    }

    var hasMotion: Bool {
        forward != 0 || lift != 0 || turn != 0 || roll != 0 || strafe != 0
    }
}

/// Constant local support plane for one call. Update height each frame for moving surfaces.
public struct LandingSurface {
    public var height: Float
    public var velocity: SIMD3<Float>

    public init(height: Float = 0, velocity: SIMD3<Float> = .zero) {
        self.height = height
        self.velocity = velocity
    }

    var local: PoweredSuitSurface {
        PoweredSuitSurface(height: height, velocity: velocity, medium: velocity == .zero ? .land : .structure)
    }
}

/// Supply the current skeletal outlets for per-jet force allocation. Both
/// vectors are in world axes. Offset is measured relative to the feet in metres.
public struct FlightOutlet {
    public enum Site: String, Decodable { case palm, sole, back, chest }
    public let site: Site
    public let offset, exhaust: SIMD3<Float>
    public var availability: Float

    public init(site: Site, offset: SIMD3<Float>, exhaust: SIMD3<Float>, availability: Float = 1) {
        self.site = site
        self.offset = offset
        self.exhaust = exhaust
        self.availability = availability
    }

    // Preserve outlet indices through bad animation frames. A broken socket
    // cannot silently enable the aggregate thrust model for an empty array.
    var pose: PoweredSuitNozzlePose {
        guard offset.isFiniteVector, exhaust.isFiniteVector,
              simd_length_squared(exhaust) > 0.000001, availability.isFinite else {
            return PoweredSuitNozzlePose(role: site, offset: .zero, normal: -worldUp, availability: 0)
        }
        return PoweredSuitNozzlePose(role: site, offset: offset, normal: unit(exhaust),
                                    availability: limit(availability, 0, 1))
    }
}

public struct JetOutput {
    public let direction: SIMD3<Float>
    public let newtons: Float
}

public struct FlightState {
    public enum Mode: String { case hover, cruise, landing, landed, impact }
    public let position, velocity, acceleration: SIMD3<Float>
    public let orientation, visualOrientation: simd_quatf
    /// Airspeed in m/s. Use the length of velocity for ground-relative speed.
    public let speed, charge, thrustG, boostSeconds: Float
    /// Animation channels. sideLoad is signed, the other three use 0...1.
    public let flightBlend, braking, climbing, sideLoad: Float
    public let mach: Float?
    public let mode: Mode
    public let jets: [JetOutput]
    public let matchingLead: Bool
    public let readyToBoard: Bool
    public let leadGuidance: LeadGuidance?
}

extension SIMD3 where Scalar == Float {
    var isFiniteVector: Bool { simd_length_squared(self).isFinite }
}

/// Pose of the host aircraft at the end of the current simulation tick.
/// A frame without a valid lead cancels an outstanding rendezvous.
public struct LeadSnapshot {
    public let position, velocity, gate, gateVelocity: SIMD3<Float>
    public let orientation: simd_quatf
    public let stallSpeed: Float
    /// The host checks stall, clearance, turn rate and canopy position.
    public let canBoard: Bool

    public init(position: SIMD3<Float>, velocity: SIMD3<Float>, orientation: simd_quatf,
                gate: SIMD3<Float>, gateVelocity: SIMD3<Float>? = nil, stallSpeed: Float = 75,
                canBoard: Bool = false) {
        self.position = position
        self.velocity = velocity
        self.gate = gate
        self.gateVelocity = gateVelocity ?? velocity
        self.orientation = orientation
        self.stallSpeed = stallSpeed
        self.canBoard = canBoard
    }

    func sample(secondsBefore dt: Float) -> Self {
        Self(position: position - velocity * dt, velocity: velocity, orientation: orientation,
             gate: gate - gateVelocity * dt, gateVelocity: gateVelocity, stallSpeed: stallSpeed,
             canBoard: canBoard)
    }

    var valid: Bool {
        let length = simd_length_squared(orientation.vector)
        return length.isFinite && length > 0.000001 && position.isFiniteVector &&
            velocity.isFiniteVector && gate.isFiniteVector && gateVelocity.isFiniteVector &&
            stallSpeed.isFinite && stallSpeed >= 0
    }
    var axes: Basis {
        let m = simd_float3x3(simd_normalize(orientation))
        return Basis(right: m.columns.0, up: m.columns.1, forward: m.columns.2)
    }
    var course: Float {
        let v = hypot(velocity.x, velocity.z) > 0.01 ? velocity : axes.forward
        return atan2(v.x, v.z)
    }
    var speed: Float { simd_length(velocity) }
}

/// Requests for the host aircraft. Angles are radians. The host owns its motion.
public struct LeadGuidance {
    public let heading, speed, bankLimit: Float
    public internal(set) var altitude: Float = 0
}
