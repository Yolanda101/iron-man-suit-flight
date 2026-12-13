import Foundation
import simd

/// Fictional powered armor. Position is the suit's world-space feet reference in
/// metres MSL. Environmental contacts are resolved by the owning gameplay mode.
struct PoweredSuitFlight: Codable {
    enum Mode: Codable { case hover, cruise, landing }

    /// Both requests are world-space accelerations in metres per second squared.
    enum Assistance { case acceleration(Vec), thrust(Vec) }

    struct Command {
        var mode: Mode = .hover
        var throttle: Float = 0
        var pitch: Float = 0
        var yaw: Float = 0
        var roll: Float = 0
        var climb: Float = 0
        var strafe: Float = 0
        var forward: Float = 0
        var landingSurface: Float? = nil
        var boost = false
        var landingVelocity: Vec = .zero
        var assistance: Assistance? = nil
        var transition: Float? = nil
        var precision: Float = 0
        var braking = false
        var nozzles: [PoweredSuitNozzlePose] = []
        var centreOfMass = worldUp * 0.91
        var pathTarget: Float? = nil
        var verticalOnly = false
        var verticalDive = false
        var verticalShare: Float = 1
        var arrestClimb = false
        var pilotRates: Vec?
        var hoverTrim:Float = 0
        var cruisingLift:Bool {
            verticalOnly && !verticalDive && pilotRates != nil && (transition ?? 0)>0.1
        }

        var hoverVerticalSpeed: Float {20 * limit(climb, -1, 1) * (1 - 0.78 * precision)+hoverTrim}
        var hoverLateralSpeed: Float {23 * limit(strafe, -1, 1) * (1 - 0.83 * precision)}

        var hoverForwardSpeed: Float {
            let input = limit(forward,-1,1)
            let speed: Float = input > 0 ? 32 + 180*limit(throttle,0,1) : 32
            return speed * input * (1 - 0.85 * precision)
        }
    }

    static let maximumMach: Float = 11
    static let maximumVacuumSpeed: Float = 9_200
    /// Powered climb cutoff. Inertial flight is allowed above this altitude.
    static let ceiling: Float = 400_000
    static let maximumAtmosphericLongitudinalG: Float = 5.2
    static let jerkGPerSecond: Float = 15.2
    static let peakPropulsiveG: Float = 13
    static let vacuumSustainedG: Float = 2
    static let vacuumBoostG: Float = 4
    static let boostDuration: Float = 8
    static let boostRechargeDuration: Float = 12
    static let actuatorTimeConstant: Float = 0.06
    static let peakAcceleration = peakPropulsiveG * Atmosphere.gravity
    static let jerk = jerkGPerSecond * Atmosphere.gravity
    // Fade out air-data assistance through the rarefied upper atmosphere.
    private static let vacuumTransitionStart: Float = 80_000
    private static let vacuumTransitionEnd: Float = 120_000
    private static let vacuumSpeedTaperStart: Float = 8_800
    private static let upwardThrustTaperStart: Float = 392_000

    private static let mass = RigidBody6DOF.Mass(
        kilograms: 285, inertia: simd_float3x3(diagonal: Vec(85, 28, 92))
    )
    // The chest port points forward in the standing suit, 0.40 m above its
    // centre of mass. A balancing jet through the centre cancels translation.
    // Tilting the suit into cruise rotates both vectors about X, preserving
    // the negative-X moment of the pair at every pose.
    private static let chestJetForce: Float = 720
    private static let chestPitchMoment: Float = -0.40 * chestJetForce

    var position: Vec
    var body: RigidBody6DOF
    private(set) var flightBlend: Float = 0
    private(set) var acceleration: Vec = .zero
    private(set) var propulsiveAcceleration: Vec
    private var actuatorDemand: Vec
    private(set) var jetCommands: [PoweredSuitJetCommand]?
    private(set) var resolvedPropulsiveG: Float?
    private(set) var chestAttitudePower: Float = 0
    private(set) var attitudePropulsiveG: Float = 0
    private(set) var secondaryJetMoment: Vec = .zero  // body-space, N m
    var mainJetForce: Vec { propulsiveAcceleration * Self.mass.kilograms }
    static var ratedJetForce: Float { peakAcceleration * mass.kilograms }
    var chestReaction: Float { Self.chestJetForce * chestAttitudePower }
    private(set) var boostActive = false
    private var boostBudget = Double(boostDuration)
    private var boostRefreshTimer: Double = 0
    private let vacuumAcceleration: Float
    private var wind: Vec = .zero

    var speed: Float { simd_length(body.velocity - wind) }
    var inVacuum: Bool { altitude >= Self.vacuumTransitionEnd }
    var mach: Float? {
        guard !inVacuum else { return nil }
        return speed / Atmosphere(altitude: altitude).soundSpeed
    }
    var altitude: Float { position.y }
    var verticalSpeed: Float { body.velocity.y }
    var propulsiveG: Float { simd_length(propulsiveAcceleration) / Atmosphere.gravity }
    var accelerationG: Float { simd_length(acceleration) / Atmosphere.gravity }
    var longitudinalAccelerationG: Float {
        simd_dot(acceleration, unit(body.velocity - wind, fallback: body.axes.forward)) / Atmosphere.gravity
    }
    var boostRemaining: Float { Float(boostBudget) }
    var boostRechargeRemaining: Float { Float(boostRefreshTimer) }

    /// Current thrust magnitude budget, before directional envelope limits.
    func availableThrustG(boost: Bool) -> Float {
        thrustEnvelope(boost: boost, vacuumBlend: Self.vacuumBlend(at: altitude)).limit / Atmosphere.gravity
    }

    init(position: Vec, yaw: Float, velocity: Vec = .zero,
         vacuumPropulsiveG: Float = PoweredSuitFlight.vacuumSustainedG) {
        precondition(vacuumPropulsiveG.isFinite && vacuumPropulsiveG > 0 && vacuumPropulsiveG <= Self.vacuumBoostG)
        self.position = position
        body = RigidBody6DOF(axes: Basis(yaw: yaw, pitch: 0, bank: 0), velocity: velocity)
        vacuumAcceleration = vacuumPropulsiveG * Atmosphere.gravity
        // Starting the suit energizes the hover jets before releasing the ground
        // support. Subsequent propulsion changes are all limited by the slew rate.
        let air = Atmosphere(altitude: position.y)
        propulsiveAcceleration = worldUp * (air.gravity * Self.upwardThrustShare(at: position.y))
        actuatorDemand = propulsiveAcceleration
    }

    mutating func powerDown() {
        secondaryJetMoment = .zero
        propulsiveAcceleration = .zero
        actuatorDemand = .zero
        jetCommands = nil
        resolvedPropulsiveG = nil
        attitudePropulsiveG = 0
        chestAttitudePower = 0
        boostActive = false
    }

    mutating func advance(_ dt: Float, command: Command, wind: Vec = .zero, powered: Bool = true) {
        guard dt > 0, dt.isFinite else { return }
        let count = max(1, Int(ceil(dt * 120)))
        let step = dt / Float(count)
        for _ in 0..<count {
            let vacuumBlend = Self.vacuumBlend(at: altitude)
            let airDataWeight = 1 - vacuumBlend
            self.wind = wind * airDataWeight
            let air = Atmosphere(altitude: altitude, wind: self.wind)
            if !powered {
                powerDown()
                let blend = flightBlend, oldVelocity = body.velocity
                body.step(step, mass: Self.mass) { sample in
                    let drag = Self.drag(sample, air: air, streamlined: blend) * airDataWeight
                    return .init(force: (drag - worldUp * air.gravity) * Self.mass.kilograms, torque: .zero)
                }
                position += body.displacement
                acceleration = (body.velocity - oldVelocity) / step
                continue
            }
            let envelope = thrustEnvelope(boost: command.boost, vacuumBlend: vacuumBlend)
            let thrustLimit = envelope.limit
            advanceBoostReserve(requested: command.boost, active: envelope.boosting, step: step)
            let blendGoal = command.transition ?? (command.mode == .cruise ? fade(15, 105, speed) : 0)
            flightBlend = approach(flightBlend, blendGoal, step * 1.8)
            let blend = flightBlend
            let oldVelocity = body.velocity
            let drag = Self.drag(body, air: air, streamlined: blend) * airDataWeight
            var target = desiredPropulsion(command, air: air, drag: drag, thrustLimit: thrustLimit)
            if command.transition != nil && !inVacuum &&
                (command.mode != .cruise || command.braking) && command.climb >= 0 && !command.arrestClimb {
                // A high-angle climb can unload before the return to hover.
                // Allow gravity to remove vertical speed while the joints and
                // nozzles develop horizontal braking and restoring moments.
                target.y = max(0,target.y)
            }
            target = envelopeLimited(target, air: air, drag: drag, airDataWeight: airDataWeight,
                                     vertical:command.verticalOnly)
            target = vacuumSpeedLimited(target, wind: air.wind, weight: vacuumBlend,vertical:command.verticalOnly)
            if target.y > 0 {
                // Begin unloading upward thrust early enough for the actuator's
                // residual to decay while still below the powered cutoff.
                let closingDistance = max(0, verticalSpeed) * (12 * Self.actuatorTimeConstant)
                target.y *= Self.upwardThrustShare(at: altitude + closingDistance)
            }
            target = Self.bounded(target, to: thrustLimit)

            let response = Self.actuatorStep(from: actuatorDemand, to: target, duration: step)
            actuatorDemand = response.end
            let thrust = response.mean
            propulsiveAcceleration = response.end
            let mass = Self.mass
            let demand = Self.torque(body, command: command, streamlined: blend, air: air,
                                     airDataWeight: airDataWeight)
            let chestGoal = Self.chestAllocation(for: demand.x)
            let previousChest = chestAttitudePower
            let valveRise = -expm1(-step / Self.actuatorTimeConstant)
            chestAttitudePower += (chestGoal - previousChest) * valveRise
            let meanChest = chestGoal + (previousChest - chestGoal) * (Self.actuatorTimeConstant * valveRise / step)
            if !command.nozzles.isEmpty {
                let actual = PoweredSuitThrustAllocation.solve(command.nozzles, centre: command.centreOfMass,
                    force: thrust * mass.kilograms, torque: body.orientation.act(demand),
                    budget: thrustLimit * mass.kilograms, chest: Self.chestJetForce * meanChest,
                    directVertical:command.verticalOnly && !command.cruisingLift,stabilize:command.pilotRates != nil)
                let rotation = body.orientation.inverse
                jetCommands = actual.commands
                propulsiveAcceleration = actual.force / mass.kilograms
                resolvedPropulsiveG = actual.totalForce / (mass.kilograms * Atmosphere.gravity)
                attitudePropulsiveG = 0
                secondaryJetMoment = rotation.act(actual.torque)
                body.step(step, mass: mass) { sample in
                    let aerodynamic = Self.drag(sample, air: air, streamlined: blend) * airDataWeight
                    return .init(force: actual.force + (aerodynamic - worldUp * air.gravity) * mass.kilograms,
                                 torque: sample.orientation.inverse.act(actual.torque))
                }
                position += body.displacement
                acceleration = (body.velocity - oldVelocity) / step
                continue
            }
            // The host may switch from animated outlets to aggregate thrust
            // at any frame. Do not retain the last frame's per-jet demand.
            jetCommands = nil
            resolvedPropulsiveG = nil
            var secondaryMoment = demand
            secondaryMoment.x -= chestGoal * Self.chestPitchMoment
            secondaryJetMoment += (secondaryMoment-secondaryJetMoment) * valveRise
            // Effective separation of the other jets in a balanced couple.
            let secondaryForce = simd_length(secondaryMoment) / 0.72
            attitudePropulsiveG = 2 * (Self.chestJetForce * chestAttitudePower + secondaryForce)
                / (mass.kilograms * Atmosphere.gravity)
            body.step(step, mass: mass) { sample in
                let aerodynamic = Self.drag(sample, air: air, streamlined: blend) * airDataWeight
                let force = thrust + aerodynamic - worldUp * air.gravity
                var moment = Self.torque(sample, command: command, streamlined: blend, air: air,
                                         airDataWeight: airDataWeight)
                // Reserve this portion of the controller request for the chest
                // actuator. Integrate its delivered impulse as the valve opens.
                moment.x += (meanChest - Self.chestAllocation(for: moment.x)) * Self.chestPitchMoment
                return .init(force: force * mass.kilograms, torque: moment)
            }
            position += body.displacement
            acceleration = (body.velocity - oldVelocity) / step
        }
    }

    private func thrustEnvelope(boost: Bool, vacuumBlend: Float) -> (limit: Float, boosting: Bool) {
        let boosting = boost && inVacuum && boostBudget > 0.000_001
        var spaceThrust = vacuumAcceleration
        if boosting {
            let reserve = Self.vacuumBoostG * Atmosphere.gravity - vacuumAcceleration
            // Start reducing the target before the timer expires, so normal
            // shutoff obeys the same physical slew law as throttle inputs.
            let releaseTime = reserve / Self.jerk + 6 * Self.actuatorTimeConstant
            spaceThrust += reserve * fade(0, releaseTime, boostRemaining)
        }
        let limit = Self.peakAcceleration + (spaceThrust - Self.peakAcceleration) * vacuumBlend
        return (limit, boosting)
    }

    private mutating func advanceBoostReserve(requested: Bool, active: Bool, step: Float) {
        boostActive = active
        if active {
            boostBudget = max(0, boostBudget - Double(step))
            boostRefreshTimer = Double(Self.boostRechargeDuration)
        } else if !requested {
            boostRefreshTimer = max(0, boostRefreshTimer - Double(step))
            if boostRefreshTimer == 0 { boostBudget = Double(Self.boostDuration) }
        }
    }

    private func desiredPropulsion(_ command: Command, air: Atmosphere, drag: Vec, thrustLimit: Float) -> Vec {
        let support = worldUp * air.gravity
        if command.verticalOnly {
            let lift=PoweredSuitVerticalControl.thrust(command:command,altitude:altitude,velocity:body.velocity,
                verticalDrag:drag.y,gravity:air.gravity,budget:thrustLimit)
            // Counter only drag while changing pose. Do not request a new
            // horizontal speed or brake the inherited aircraft velocity.
            return command.cruisingLift ? lift-Vec(drag.x,0,drag.z):lift
        }
        if let assistance = command.assistance {
            switch assistance {
            case let .acceleration(net): return support - drag + net
            case let .thrust(thrust): return thrust
            }
        }
        let transition = command.transition ?? (command.mode == .cruise ? Float(1) : 0)
        let forward = unit(Vec(body.axes.forward.x, 0, body.axes.forward.z))
        var cruise: Vec = .zero
        if transition > 0 {
            if command.forward < 0 || command.braking {
                let braking=Self.bounded((body.velocity-air.wind)*1.95,to:max(0,thrustLimit-air.gravity))
                return support-braking-drag
            }
            let lift = limit(command.climb, -1, 1) * 0.65 * air.gravity
            let axial = max(0, thrustLimit * thrustLimit - air.gravity * air.gravity).squareRoot()
            cruise = body.axes.forward * (axial * limit(command.throttle, 0, 1)) + support + worldUp * lift
            if command.pathTarget != nil {
                let velocity=body.velocity-air.wind
                let horizontal=Vec(velocity.x,0,velocity.z)
                let crossTrack=horizontal-forward*simd_dot(horizontal,forward)
                let requestedClimb=command.climb*(20+min(120,speed*0.30)*transition)
                let vertical=max(0,support.y+(requestedClimb-velocity.y)*1.75-drag.y)
                cruise=forward*(axial*limit(command.throttle,0,1))-crossTrack*0.72+worldUp*vertical
            }
            if transition >= 1 {return cruise}
        }

        let right = simd_cross(worldUp, forward)
        if command.mode == .landing {
            let targetVelocity = PoweredSuitLanding.approachVelocity(height:command.landingSurface.map {position.y-$0},
                relativeVelocity:body.velocity-command.landingVelocity,surfaceVelocity:command.landingVelocity)
            return support + (targetVelocity - body.velocity) * 2 - drag
        }

        let reference = command.transition == nil ? Vec.zero : command.landingVelocity
        let targetVelocity = reference + forward * command.hoverForwardSpeed
            + right * command.hoverLateralSpeed + worldUp * command.hoverVerticalSpeed
        // Retain gravity support as horizontal demand grows. Saturating the
        // combined vector would otherwise trade away lift during acceleration.
        let supportBudget=air.gravity*Self.upwardThrustShare(at:position.y)
        let correction = Self.bounded((targetVelocity-body.velocity)*1.95,to:max(0,thrustLimit-supportBudget))
        let hover = support + correction - drag
        return hover + (cruise - hover) * transition
    }

    private func envelopeLimited(_ propulsion: Vec, air: Atmosphere, drag: Vec,
                                 airDataWeight: Float, vertical: Bool) -> Vec {
        guard airDataWeight > 0 else { return propulsion }
        let freeAcceleration = drag - worldUp * air.gravity
        let windRelativeVelocity = body.velocity - air.wind
        let airspeed = simd_length(windRelativeVelocity)
        let flow = unit(windRelativeVelocity, fallback: body.axes.forward)
        let relativeAcceleration = simd_dot(propulsiveAcceleration + freeAcceleration, flow)
        let remainingAfterSlew = Self.settlingImpulse(max(0, relativeAcceleration))
        let envelope = Self.speedLimit(at: position.y, air: air)
        // Feed forward the changing limit in a climb/dive, so a limit expressed
        // in Mach is honoured when the local speed of sound changes.
        let nextAltitude = position.y + verticalSpeed * 0.1
        let nextLimit = Self.speedLimit(at: nextAltitude, air: Atmosphere(altitude: nextAltitude))
        let limitChange = (nextLimit - envelope) * 10
        let machAllowance = (envelope - airspeed - remainingAfterSlew) * 1.5 + limitChange
        let maxAlongAcceleration = vertical ? machAllowance :
            min(Self.maximumAtmosphericLongitudinalG * Atmosphere.gravity, machAllowance)
        let excess = simd_dot(propulsion + freeAcceleration, flow) - maxAlongAcceleration
        return Self.removeAlongTrack(max(0,excess)*airDataWeight,from:propulsion,flow:flow,vertical:vertical)
    }

    private func vacuumSpeedLimited(_ propulsion: Vec, wind: Vec, weight: Float, vertical: Bool) -> Vec {
        guard weight > 0 else { return propulsion }
        let velocity = body.velocity - wind
        let speed = simd_length(velocity)
        guard speed > 0 else { return propulsion }
        let flow = velocity / speed
        let carriedAcceleration = max(0, simd_dot(propulsiveAcceleration, flow))
        let projectedSpeed = speed + Self.settlingImpulse(carriedAcceleration)
        let progress = limit((projectedSpeed - Self.vacuumSpeedTaperStart)
            / (Self.maximumVacuumSpeed - Self.vacuumSpeedTaperStart), 0, 1)
        let forwardAcceleration = max(0, simd_dot(propulsion, flow))
        // The taper starts with zero slope and removes only positive thrust
        // along the velocity. Momentum, steering and braking remain available.
        return Self.removeAlongTrack(forwardAcceleration*progress*progress*weight,
                                    from:propulsion,flow:flow,vertical:vertical)
    }

    private static func removeAlongTrack(_ reduction: Float, from propulsion: Vec, flow: Vec,
                                         vertical: Bool) -> Vec {
        if !vertical {return propulsion-flow*reduction}
        // A speed limiter may unload the commanded vertical thrust. It must
        // not create a horizontal braking input that the pilot never gave.
        let along=simd_dot(propulsion,flow)
        return along>0.0001 ? propulsion*(1-limit(reduction/along,0,1)):propulsion
    }

    private static func settlingImpulse(_ acceleration: Float) -> Float {
        let threshold = jerk * actuatorTimeConstant
        // Area of the rate-limited linear section plus the exponential tail.
        return acceleration <= threshold
            ? acceleration * actuatorTimeConstant
            : (acceleration * acceleration + threshold * threshold) / (2 * jerk)
    }

    private static func actuatorStep(from current: Vec, to target: Vec, duration: Float) -> (end: Vec, mean: Vec) {
        let error = target - current
        let distance = Double(simd_length(error))
        guard distance > 0 else { return (current, current) }
        let direction = error / Float(distance)
        let dt = Double(duration)
        let tau = Double(actuatorTimeConstant)
        let rate = Double(jerk)
        // With a constant target the error direction cannot rotate. Its length
        // first falls linearly at the slew limit, then exponentially. Both
        // pieces have the same derivative at error = rate * tau.
        let linearTime = min(dt, max(0, (distance - rate * tau) / rate))
        let linearChange = rate * linearTime
        let tailError = distance - linearChange
        let tailTime = dt - linearTime
        let relaxed = -expm1(-tailTime / tau)
        let totalChange = linearChange + tailError * relaxed

        // Integrate the thrust impulse over the whole step. Returning the new
        // endpoint as a force would accelerate prematurely on throttle-up.
        let meanChange = (0.5 * linearChange * linearTime + linearChange * tailTime
            + tailError * (tailTime - tau * relaxed)) / dt
        return (current + direction * Float(totalChange), current + direction * Float(meanChange))
    }

    private static func upwardThrustShare(at altitude: Float) -> Float {
        1 - fade(upwardThrustTaperStart, ceiling, altitude)
    }

    private static func vacuumBlend(at altitude: Float) -> Float {
        fade(vacuumTransitionStart, vacuumTransitionEnd, altitude)
    }

    private static func speedLimit(at height: Float, air: Atmosphere) -> Float {
        let bound = 3.5 + (maximumMach - 3.5) * fade(1_500, 11_000, height)
        return bound * air.soundSpeed
    }

    private static func drag(_ sample: RigidBody6DOF, air: Atmosphere, streamlined: Float) -> Vec {
        let relative = sample.velocity - air.wind
        let speed = simd_length(relative)
        guard speed > 0.01 else { return .zero }
        let flow = relative / speed
        let frontal = abs(simd_dot(sample.axes.forward, flow)) * streamlined
        let crossFlow = 1 - frontal * frontal
        let area = 0.028 + 0.24 * crossFlow
        let mach = speed / air.soundSpeed
        let wave = 1 + 0.19 * fade(0.76, 1.4, mach) + 0.09 * fade(3.5, 9, mach)
        let acceleration = 0.5 * air.density * speed * speed * area * wave / mass.kilograms
        return -flow * acceleration
    }

    private static func torque(_ sample: RigidBody6DOF, command: Command,
                               streamlined: Float, air: Atmosphere, airDataWeight: Float) -> Vec {
        let yaw = limit(command.yaw, -1, 1)
        let transition = command.transition ?? (command.mode == .cruise ? Float(1) : 0)
        let level = sample.orientation.inverse.act(worldUp)
        let tiltError = simd_cross(worldUp, level)
        let tilt = atan2(simd_length(tiltError), simd_dot(worldUp, level))
        let correctionAxis = unit(tiltError, fallback: Vec(0, 0, 1))
        let hover = correctionAxis * min(2.4, tilt * 3.4) + level * (yaw * 1.7)
        var omegaGoal = hover
        if let rates=command.pilotRates {
            omegaGoal=rates
        } else if transition > 0 && !command.verticalOnly {
            let mach = simd_length(sample.velocity - air.wind) / air.soundSpeed
            // High-speed turns retain inertia and reduce voluntary angular
            // rates. The pilot can still execute continuous rolls and loops.
            let pace = 1 - 0.92 * fade(0.65, 8, mach) * airDataWeight
            let elevation = asin(limit(sample.axes.forward.y,-1,1))
            let pitch = command.pathTarget.map {limit(($0-elevation)*2.5,-1,1)} ?? command.pitch
            let cruise = Vec(-limit(pitch, -1, 1) * 2.3 * pace,
                            yaw * 1.8 * pace,
                            -limit(command.roll, -1, 1) * (2.2 + 0.8 * streamlined))
            omegaGoal += (cruise - hover) * transition
        }
        let momentum = mass.inertia * sample.omega
        let response:Float=command.pilotRates == nil ? 6:13
        let requested = mass.inertia * ((omegaGoal - sample.omega) * response) + simd_cross(sample.omega, momentum)
        return bounded(requested, to: 1550)
    }

    private static func bounded(_ vector: Vec, to magnitude: Float) -> Vec {
        let length = simd_length(vector)
        return length > magnitude ? vector * (magnitude / length) : vector
    }

    private static func chestAllocation(for pitchMoment: Float) -> Float {
        limit(0.45 * pitchMoment / chestPitchMoment, 0, 1)
    }
}
