import Foundation
import simd

/// Standalone game host for the flight, guidance, attitude and energy solvers.
/// Position is the reference point at the feet. World axes are +X right,
/// +Y up, +Z forward. State and inputs are independent for each pilot.
public struct FlightController {
    private var flight: PoweredSuitFlight
    private var controls = PoweredSuitPilotControls()
    private var posture = PoweredSuitFlightPosture()
    private var assist: JarvisFlightAssist?
    private var reactor: PoweredSuitReactor
    private var regime: PoweredSuitFlight.Mode
    private var contact: FlightState.Mode?
    private var throttle: Float = 0
    private var launchTime: Float = 0
    private var rendezvous: ArmoredRendezvous?
    private var guidance: LeadGuidance?
    private var ready = false

    public init(position: SIMD3<Float> = SIMD3(0, 120, 0), yaw: Float = 0,
                velocity: SIMD3<Float> = .zero, charge: Float = 1) {
        precondition(position.isFiniteVector && velocity.isFiniteVector && yaw.isFinite)
        flight = PoweredSuitFlight(position: position, yaw: yaw, velocity: velocity)
        reactor = PoweredSuitReactor(charge: charge)
        regime = hypot(velocity.x, velocity.z) > 70 || flight.inVacuum ? .cruise : .hover
    }

    private var visualAttitude: simd_quatf {
        let tilt = simd_quatf(angle: flight.flightBlend * .pi / 2, axis: Vec(1, 0, 0))
        return flight.body.orientation * tilt * posture.rotation(flightBlend: flight.flightBlend)
    }

    public var state: FlightState {
        let mode: FlightState.Mode
        switch regime {
        case .landing: mode = .landing
        case .cruise: mode = .cruise
        case .hover: mode = .hover
        }
        return FlightState(position: flight.position, velocity: flight.body.velocity,
            acceleration: contact == nil ? flight.acceleration : .zero, orientation: flight.body.orientation,
            visualOrientation: visualAttitude, speed: flight.speed, charge: reactor.charge,
            thrustG: flight.resolvedPropulsiveG ?? flight.propulsiveG, boostSeconds: flight.boostRemaining,
            flightBlend: flight.flightBlend, braking: posture.braking,
            climbing: posture.climbing, sideLoad: posture.sideLoad,
            mach: flight.mach, mode: contact ?? mode,
            jets: (flight.jetCommands ?? []).map { JetOutput(direction: $0.direction, newtons: $0.force) },
            matchingLead: rendezvous != nil, readyToBoard: ready, leadGuidance: guidance)
    }

    /// Begin a two-way rendezvous. Supply updated host snapshots in step().
    /// Manual input overrides recall. A landed suit uses its normal lift-off.
    @discardableResult public mutating func recall(_ lead: LeadSnapshot) -> Bool {
        guard lead.valid, reactor.isPowered, contact != .impact else { return false }
        if contact == .landed && !takeOff() { return false }
        controls = PoweredSuitPilotControls()
        assist = nil
        regime = .hover
        throttle = 0
        ready = false
        rendezvous = ArmoredRendezvous(aircraft: lead, suit: flight)
        guidance = nil
        return true
    }

    public mutating func cancelRecall() {
        guard rendezvous != nil else { return }
        rendezvous = nil
        guidance = nil
        ready = false
        controls = PoweredSuitPilotControls()
        assist = nil
        regime = hypot(flight.body.velocity.x, flight.body.velocity.z) >= 70 || flight.inVacuum ? .cruise : .hover
    }

    /// Returns the accepted portion of the requested battery fraction.
    @discardableResult public mutating func recharge(by fraction: Float) -> Float {
        reactor.recharge(upTo: fraction)
    }

    @discardableResult public mutating func takeOff() -> Bool {
        guard contact == .landed, reactor.spend(0.00035) else { return false }
        let forward = flight.body.axes.forward
        flight = PoweredSuitFlight(position: flight.position, yaw: atan2(forward.x, forward.z),
                                   velocity: flight.body.velocity)
        contact = nil
        launchTime = 1.1
        throttle = 0
        regime = .hover
        controls = PoweredSuitPilotControls()
        posture = PoweredSuitFlightPosture()
        assist = nil
        return true
    }

    /// Advance up to one simulated second. Pass the current ground sample and,
    /// for look-ahead, a terrain elevation function. Invalid time steps are ignored.
    @discardableResult public mutating func step(
        _ input: PilotInput, dt: Float, surface: LandingSurface = LandingSurface(),
        wind: SIMD3<Float> = .zero, lead: LeadSnapshot? = nil,
        outlets: [FlightOutlet] = [], terrain: ((SIMD3<Float>) -> Float)? = nil
    ) -> FlightState {
        guard dt.isFinite, dt > 0, dt <= 1, surface.height.isFinite,
              surface.velocity.isFiniteVector, wind.isFiniteVector else { return state }
        let active = input.filtered
        if active.hasMotion || active.brake || active.landing || lead?.valid != true || !reactor.isPowered {
            cancelRecall()
        }
        let count = max(1, Int(ceil(dt * 60)))
        let delta = dt / Float(count)
        let poses = outlets.map(\.pose)
        for index in 0..<count {
            if contact == .impact { break }
            var plane = surface.local
            let remaining = delta * Float(count - index - 1)
            if remaining > 0 {
                plane = PoweredSuitSurface(height: surface.height - surface.velocity.y * remaining,
                                            velocity: surface.velocity, medium: plane.medium)
            }
            if contact == .landed {
                flight.body.velocity = plane.velocity
                // Integrate a deck step or a powered lift-off, never both.
                if active.lift <= 0 || active.landing || !takeOff() {
                    flight.position += plane.velocity * delta
                    flight.position.y = plane.height
                    continue
                }
            }
            let host = lead.map { $0.sample(secondsBefore: remaining) }
            advance(active, dt: delta, plane: plane, wind: wind, host: host, outlets: poses) { point in
                guard let h = terrain?(point), h.isFinite else { return plane.height }
                return h
            }
        }
        return state
    }

    private mutating func advance(_ input: PilotInput, dt: Float, plane: PoweredSuitSurface,
                                  wind: Vec, host: LeadSnapshot?, outlets: [PoweredSuitNozzlePose],
                                  heightAhead: (Vec) -> Float) {
        let initial = flight
        let requested = command(input, dt: dt, plane: plane, host: host, heightAhead: heightAhead)
        var command = requested
        command.nozzles = outlets
        command.centreOfMass = visualAttitude.act(worldUp) * 0.91
        launchTime = max(0, launchTime - dt)
        if reactor.isPowered {
            flight.advance(dt, command: command, wind: wind)
            let first = initial.resolvedPropulsiveG ?? initial.propulsiveG
            let last = flight.resolvedPropulsiveG ?? flight.propulsiveG
            let funded = reactor.supply(dt, propulsiveG: (first + last) * 0.5,
                attitudeG: (initial.attitudePropulsiveG + flight.attitudePropulsiveG) * 0.5,
                boosting: flight.boostActive, radarOn: false)
            if funded < dt {
                flight = initial
                flight.advance(funded, command: command, wind: wind)
                flight.advance(dt - funded, command: command, wind: wind, powered: false)
            }
        } else {
            flight.advance(dt, command: command, wind: wind, powered: false)
        }
        posture.advance(dt, flight: flight, command: command)
        if let host, let plan = rendezvous {
            ready = plan.readyForCanopy && host.canBoard &&
                simd_distance(flight.position, host.gate) < 0.8 &&
                simd_distance(flight.body.velocity, host.gateVelocity) < 2.4
        }
        if !reactor.isPowered { cancelRecall() }
        if flight.altitude <= plane.height && flight.verticalSpeed <= plane.velocity.y {
            let relative = flight.body.velocity - plane.velocity
            let safe = PoweredSuitLanding.accepts(relativeVelocity: relative,
                                                   upright: simd_dot(flight.body.axes.up, worldUp))
            contact = safe ? .landed : .impact
            flight.position.y = plane.height
            flight.body.velocity = plane.velocity
            flight.powerDown()
            cancelRecall()
        }
    }

    private mutating func command(_ input: PilotInput, dt: Float, plane: PoweredSuitSurface,
                                  host: LeadSnapshot?, heightAhead: (Vec) -> Float) -> PoweredSuitFlight.Command {
        let relative = flight.body.velocity - plane.velocity *
            PoweredSuitLanding.deckWeight(surface: plane, altitude: flight.altitude)
        let speed = hypot(relative.x, relative.z)
        if input.brake {
            controls.stop()
            regime = .hover
            throttle = 0
        } else if input.landing {
            regime = .landing
        } else if regime == .landing {
            regime = .hover
        }
        let joining = rendezvous != nil
        let axes = input.brake || joining || input.landing ? PilotInput() : input
        let vertical = axes.lift != 0 && axes.forward == 0 && axes.strafe == 0 && axes.roll == 0
        throttle = controls.power(throttle, forward: axes.forward, dt: dt, inVacuum: flight.inVacuum)
        if regime == .hover && axes.forward > 0 && (speed >= 70 || flight.inVacuum) && launchTime <= 0 {
            regime = .cruise
            throttle = max(0.35, throttle)
        }
        let cruise = regime == .cruise || (regime == .hover && axes.forward > 0 && launchTime <= 0)
        let moving = axes.forward != 0 || axes.strafe != 0 || axes.lift != 0 || joining
        controls.advance(dt, flight: flight, surface: plane, movement: moving,
                         cruiseRequested: joining ? speed >= 70 : cruise, reverseHeld: axes.forward < 0,
                         autonomousBrake: regime == .landing)
        if regime == .cruise && controls.pilotBraking && speed < 45 { regime = .hover }
        if let host, joining {
            rendezvous?.advance(aircraft: host, suit: flight, dt: dt)
            if let plan = rendezvous {
                var order = plan.guidance(aircraft: host, stallSpeed: host.stallSpeed)
                order.altitude = plan.altitude
                guidance = order
                if launchTime <= 0 {
                    let goal = plan.intent(for: flight, aircraft: host, gate: host.gate,
                                           gateVelocity: host.gateVelocity, dt: dt)
                    return JarvisFlightAssist.autonomousCommand(goal, flight: flight, surface: plane,
                        transition: controls.transition, precision: 0, heightAhead: heightAhead)
                }
            }
        }
        var floor = plane.height
        if vertical && axes.lift < 0 && speed > 5 {
            let drift = Vec(relative.x, 0, relative.z)
            floor = max(floor, heightAhead(flight.position + drift), heightAhead(flight.position + drift * 2.8))
        }
        let dive = controls.verticalControl.update(descending: vertical && axes.lift < 0,
            clearance: flight.altitude - floor, verticalSpeed: relative.y,
            thrust: flight.availableThrustG(boost: input.boost) * Atmosphere.gravity,
            gravity: Atmosphere(altitude: flight.altitude).gravity)
        let precision = launchTime > 0 ? min(0.2, controls.precision) : controls.precision
        let climb = vertical ? axes.lift : launchTime > 0 ? max(0.42, axes.lift) : axes.lift
        var request = PoweredSuitFlight.Command(
            mode: vertical ? .hover : regime, throttle: throttle, pitch: axes.lift, yaw: axes.turn,
            roll: axes.roll, climb: climb, strafe: axes.strafe, forward: controls.pilotBraking ? 0 : axes.forward,
            landingSurface: floor, boost: input.boost,
            landingVelocity: regime == .landing ? plane.velocity :
                plane.velocity * PoweredSuitLanding.deckWeight(surface: plane, altitude: flight.altitude),
            transition: controls.transition, precision: precision,
            braking: controls.pilotBraking || controls.stopping,
            pathTarget: flight.inVacuum ? nil : axes.lift * 40 * radians,
            verticalOnly: vertical, verticalDive: dive)
        if joining { return request }
        if regime == .landing || !reactor.isPowered {
            controls.handling = nil
        } else {
            var handling = controls.handling ?? PoweredSuitHandling()
            handling.shape(&request, flight: flight, dt: dt, assisted: input.assisted)
            controls.handling = handling
        }
        if input.assisted && reactor.isPowered {
            if assist == nil { assist = JarvisFlightAssist() }
            request = assist!.guide(request, flight: flight, charge: reactor.charge,
                                    surface: plane, dt: dt, heightAhead: heightAhead)
        } else { assist = nil }
        return request
    }
}
