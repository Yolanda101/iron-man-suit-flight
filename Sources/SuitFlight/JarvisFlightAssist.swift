import simd

/// Pilot commands are translated into acceleration requests. The suit's existing
/// flight solver supplies the forces, actuator response and energy accounting.
struct JarvisFlightAssist: Codable {
    private var previousMode: PoweredSuitFlight.Mode?
    private var hoverPoint: Vec?
    private var cruiseAltitude: Float?
    private var deckReference = Vec.zero

    private static func bounded(_ v: Vec, _ maximum: Float) -> Vec {
        let length = simd_length(v)
        return length > maximum ? v*(maximum/length) : v
    }

    mutating func guide(_ input: PoweredSuitFlight.Command, flight: PoweredSuitFlight, charge: Float,
                        surface: PoweredSuitSurface, dt: Float, heightAhead: (Vec)->Float) -> PoweredSuitFlight.Command {
        guard charge > 0, dt > 0 else { return input }
        var command = input
        let firstSample = previousMode == nil
        if previousMode != input.mode {
            hoverPoint = nil
            cruiseAltitude = nil
            previousMode = input.mode
        }
        let economy = 0.55 + 0.45*fade(0.015,0.15,charge)
        command.boost = input.boost && flight.inVacuum && charge >= 0.08 &&
            (input.mode != .cruise || input.throttle > 0.01)
        let gravity = Atmosphere(altitude:flight.altitude).gravity
        let thrust = flight.availableThrustG(boost:command.boost)*Atmosphere.gravity
        let braking = max(1,0.78*thrust-gravity)
        let height = flight.altitude-surface.height
        // The keyboard and stabilizer share cruise targets. Add the safety
        // floor and the reserve economy here without integrating a second hold.
        if case .acceleration(var requested)? = command.assistance, command.pilotRates != nil {
            if command.forward>0 {requested *= economy}
            if height<4_000 {
                requested.y=Self.terrainAcceleration(requested.y,flight:flight,surface:surface,
                    braking:braking,margin:8,heightAhead:heightAhead)
            }
            command.assistance = .acceleration(requested)
            return command
        }
        let deckWeight=PoweredSuitLanding.deckWeight(surface:surface,altitude:flight.altitude)
        if input.transition == nil || firstSample {deckReference=surface.velocity*deckWeight}
        else {deckReference += (surface.velocity*deckWeight-deckReference)*(1-exp(-dt*4))}
        let reference = deckReference
        let axes = flight.body.axes, velocity = flight.body.velocity
        let groundForward = unit(Vec(axes.forward.x,0,axes.forward.z),
                                 fallback:unit(simd_cross(axes.right,worldUp)))
        let groundRight = simd_cross(worldUp,groundForward)
        var desired: Vec
        let motion = groundForward*input.hoverForwardSpeed + groundRight*input.hoverLateralSpeed
            + worldUp*input.hoverVerticalSpeed

        switch command.mode {
        case .hover:
            let relative = velocity-reference
            if motion != .zero {hoverPoint = nil}
            if motion == .zero && hoverPoint == nil && simd_length(relative)<1 { hoverPoint = flight.position }
            var target = reference + motion
            if var anchor = hoverPoint {
                anchor += reference*dt
                hoverPoint = anchor
                target += Self.bounded((anchor-flight.position)*0.95,12)
            }
            desired = Self.bounded((target-velocity)*2.2,braking)
        case .landing:
            let target = PoweredSuitLanding.approachVelocity(height:height,relativeVelocity:velocity-surface.velocity,
                                                            surfaceVelocity:surface.velocity)
            desired = Self.bounded((target-velocity)*2.4,braking)
        case .cruise:
            if input.forward < 0 || input.braking {
                let target = reference + worldUp*input.hoverVerticalSpeed
                let correction=Self.bounded((target-velocity)*2.2,braking)
                command.assistance=flight.inVacuum ? .thrust(correction) : .acceleration(correction)
                return command
            }
            if flight.inVacuum {
                // Inertial coasting includes gravity. Facing a new direction alone
                // must not consume thrust or remove the existing transverse velocity.
                command.assistance = .thrust(axes.forward*(thrust*command.throttle*economy))
                return command
            }
            let horizontal = Vec(velocity.x,0,velocity.z)
            let crossTrack = horizontal-groundForward*simd_dot(horizontal,groundForward)
            let drive = thrust*command.throttle*economy
            // Leave axial drag to the solver. Side jets bring the flight path
            // towards the nose while retaining momentum through the turn.
            desired = axes.forward*drive - Self.bounded(crossTrack*0.85,braking*0.7)
            if input.pitch == 0 {
                if cruiseAltitude == nil {
                    let vy=velocity.y
                    cruiseAltitude=flight.altitude+vy*abs(vy)/(2*braking)
                }
                let error = (cruiseAltitude ?? flight.altitude)-flight.altitude
                let targetClimb = limit(error*0.8,-70,70)
                desired.y = limit((targetClimb-velocity.y)*1.75,-braking,braking)
                if axes.up.y > 0.1 {command.pitch = limit(-axes.forward.y*1.8,-0.65,0.65)}
            } else {
                cruiseAltitude = nil
                if let blend=input.transition {
                    let targetClimb = input.climb*(20 + min(145,flight.speed*0.30)*blend)
                    desired.y = limit((targetClimb-velocity.y)*1.7,-braking,braking)
                    let pathPitch = atan2(targetClimb,max(32,simd_length(horizontal)))
                    command.pathTarget = pathPitch
                }
            }
            if input.roll == 0 && hypot(axes.right.y,axes.up.y)>0.05 {
                command.roll = limit(atan2(axes.right.y,axes.up.y)*1.4,-1,1)
            }
            if input.yaw == 0 && input.roll != 0 && axes.up.y > 0.15 {
                command.yaw = limit(-axes.right.y*0.65,-0.6,0.6)
            }
        }

        if input.mode != .landing && !flight.inVacuum && height < 4_000 {
            desired.y = Self.terrainAcceleration(desired.y,flight:flight,surface:surface,
                braking:braking,margin:input.mode == .cruise ? 8:0.65,heightAhead:heightAhead)
        }
        if command.mode == .cruise {
            // Request propulsive acceleration, preserving aerodynamic drag on the
            // horizontal axes and feeding the altitude controller's gravity support.
            var cruise = desired+worldUp*gravity
            if input.transition != nil && input.climb >= 0 {cruise.y=max(0,cruise.y)}
            if let blend=input.transition,blend<1 {
                let hover = Self.bounded((reference+motion-velocity)*2.2,braking) + worldUp*gravity
                var thrustDemand = hover + (cruise-hover)*blend
                let floor = Self.terrainAcceleration(thrustDemand.y-gravity,flight:flight,surface:surface,
                    braking:braking,margin:0.65,heightAhead:heightAhead)
                thrustDemand.y = floor+gravity
                command.assistance = .thrust(thrustDemand)
            } else {
                command.assistance = .thrust(cruise)
            }
        } else {
            command.assistance = .acceleration(desired)
        }
        return command
    }

    /// Guidance can request a velocity and direction. Forces still pass
    /// through the suit's jerk, thrust, attitude and energy limits.
    static func regime(_ intent: JarvisFlightIntent, flight: PoweredSuitFlight) -> PoweredSuitFlight.Mode {
        if intent.landing {return .landing}
        return flight.inVacuum || max(flight.speed,simd_length(intent.velocity))>83 ? .cruise : .hover
    }

    static func autonomousCommand(_ intent: JarvisFlightIntent, flight: PoweredSuitFlight,
                                  surface: PoweredSuitSurface, transition: Float? = nil, precision: Float = 0,
                                  heightAhead: (Vec)->Float) -> PoweredSuitFlight.Command {
        let axes=flight.body.axes
        let mode=regime(intent,flight:flight)
        let gravity=Atmosphere(altitude:flight.altitude).gravity
        let thrust=flight.availableThrustG(boost:false)*Atmosphere.gravity
        let budget=max(1,0.68*thrust-(flight.inVacuum ? 0:gravity))
        let airborneSpeed=hypot(intent.velocity.x,intent.velocity.z)
        var command=PoweredSuitFlight.Command(mode:mode,landingSurface:surface.height,
                                              landingVelocity:surface.velocity,transition:transition,precision:precision)
        if let look=intent.lookDirection {
            let currentHeading=atan2(axes.forward.x,axes.forward.z)
            let nextHeading=atan2(look.x,look.z)
            if hypot(look.x,look.z)>0.001 {
                command.yaw=limit(angleDelta(currentHeading,nextHeading)*1.6,-1,1)
            }
            if mode == .cruise {
                let tilt=atan2(look.y,hypot(look.x,look.z))
                let pitch=atan2(axes.forward.y,hypot(axes.forward.x,axes.forward.z))
                command.pitch=limit((tilt-pitch)*1.5,-1,1)
                if transition != nil && !flight.inVacuum {command.pathTarget=limit(tilt,-0.85,0.85)}
            }
        } else if mode == .cruise {
            command.pitch=limit(-axes.forward.y*1.6,-0.65,0.65)
            if transition != nil && !flight.inVacuum {command.pathTarget=0}
        }
        if mode == .cruise && hypot(axes.right.y,axes.up.y)>0.05 {
            command.roll=limit(atan2(axes.right.y,axes.up.y)*1.4,-1,1)
        }
        if intent.landing {
            let height=max(0,flight.altitude-surface.height)
            let target=PoweredSuitLanding.approachVelocity(height:height,relativeVelocity:flight.body.velocity-surface.velocity,
                                                          surfaceVelocity:surface.velocity)
            command.assistance = .acceleration(bounded((target-flight.body.velocity)*2.1,budget))
            return command
        }
        if flight.inVacuum && intent.coasting {
            command.assistance = .thrust(.zero)
            return command
        }
        // Near the deck, request speed relative to the moving surface. The
        // same approach scale used by manual translations constrains guidance.
        let deckWeight=PoweredSuitLanding.deckWeight(surface:surface,altitude:flight.altitude)
        let deckVelocity=surface.velocity*deckWeight
        let relativeGoal=(intent.velocity-deckVelocity)*(1-0.65*precision)
        var desired=bounded((deckVelocity+relativeGoal-flight.body.velocity)*1.25,budget)
        if flight.inVacuum {
            command.assistance = .thrust(desired)
            return command
        }
        if flight.altitude-surface.height < 4_000 {
            let margin=airborneSpeed>110 ? Float(25):flight.altitude-surface.height<16 ? 1.8:8
            desired.y=terrainAcceleration(desired.y,flight:flight,surface:surface,braking:budget,
                                        margin:margin,requestedVelocity:intent.velocity,heightAhead:heightAhead)
        }
        command.assistance = .acceleration(desired)
        return command
    }

    // Reserve upward acceleration for the projected path. Autonomous requests
    // also sample their new course before the suit has accelerated onto it.
    private static func terrainAcceleration(_ requested: Float,flight: PoweredSuitFlight,surface:PoweredSuitSurface,
                                            braking: Float,margin: Float,requestedVelocity:Vec?=nil,
                                            heightAhead:(Vec)->Float) -> Float {
        let velocity=flight.body.velocity
        let descent=max(0,-velocity.y)
        let look=limit(1.2+descent/braking,1.2,5)
        var floor=surface.height
        var demand=requested
        let horizontal=Vec(velocity.x,0,velocity.z)
        for index in 1...4 {
            let time=look*Float(index)/4
            var ground=heightAhead(flight.position+horizontal*time)
            if let velocity=requestedVelocity {
                let proposed=Vec(velocity.x,0,velocity.z)
                ground=max(ground,heightAhead(flight.position+(horizontal+proposed)*(time*0.5)))
            }
            let needed=2*(ground+margin-flight.altitude-velocity.y*time)/(time*time)
            demand=max(demand,min(braking,needed))
            if index==1 {floor=max(floor,ground)}
        }
        let stopping=descent*descent/(2*braking)+descent*PoweredSuitFlight.actuatorTimeConstant
        if descent>0 && flight.altitude-floor-margin<=stopping {return braking}
        return demand
    }
}
