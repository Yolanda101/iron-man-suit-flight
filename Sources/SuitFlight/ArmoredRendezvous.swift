import simd

/// The aircraft turns towards a projected intercept while the suit closes on a
/// moving station off the aircraft's left side. Terminal guidance holds a
/// steady aircraft course so the suit can match the doorway's actual motion.
struct ArmoredRendezvous: Codable {
    enum Stage: Codable {case intercept, formation}
    private(set) var stage:Stage
    private(set) var heading:Float
    private(set) var altitude:Float

    init(aircraft:LeadSnapshot,suit:PoweredSuitFlight) {
        let offset=suit.position-aircraft.position
        stage=simd_length(offset)>620 ? .intercept:.formation
        heading=stage == .intercept ? Self.interceptHeading(aircraft:aircraft,suit:suit):aircraft.course
        altitude=stage == .intercept ? Self.interceptAltitude(suit):aircraft.position.y
    }

    mutating func advance(aircraft:LeadSnapshot,suit:PoweredSuitFlight,dt:Float) {
        let offset=suit.position-aircraft.position
        let distance=simd_length(offset)
        let closing=max(0,-simd_dot(suit.body.velocity-aircraft.velocity,unit(offset,fallback:.zero)))
        if stage == .intercept && distance < 620+min(520,closing*1.2) {
            stage = .formation
            heading=aircraft.course
            altitude=aircraft.position.y
        } else if stage == .formation && distance>3000 {
            stage = .intercept
        }
        if stage == .intercept {
            let next=Self.interceptHeading(aircraft:aircraft,suit:suit)
            heading=wrapAngle(heading+angleDelta(heading,next)*(1-exp(-dt*5)))
            altitude=Self.interceptAltitude(suit)
        }
    }

    private static func interceptHeading(aircraft:LeadSnapshot,suit:PoweredSuitFlight)->Float {
        let offset=suit.position-aircraft.position
        let distance=hypot(offset.x,offset.z)
        let velocity=suit.body.velocity
        let time=limit(distance/450,0,7)
        let lead=Vec(velocity.x,0,velocity.z)*time
        let prediction=offset+lead*min(1,distance*0.42/max(1,simd_length(lead)))
        if hypot(prediction.x,prediction.z)<12 {return aircraft.course}
        return atan2(prediction.x,prediction.z)
    }

    private static func interceptAltitude(_ suit:PoweredSuitFlight)->Float {
        suit.position.y+limit(suit.verticalSpeed,-100,100)*1.4-25
    }

    func guidance(aircraft:LeadSnapshot,stallSpeed:Float)->LeadGuidance {
        let turn=abs(angleDelta(aircraft.course,heading))
        let turning=fade(12*radians,62*radians,turn)
        let interceptSpeed:Float=265-92*turning
        let formationSpeed=limit(aircraft.speed,155,205)
        let minimum=stallSpeed*(stage == .intercept ? 1.52:1.30)
        let speed=max(minimum,stage == .intercept ? interceptSpeed:formationSpeed)
        return LeadGuidance(heading:heading,speed:speed,
                                bankLimit:(stage == .intercept ? 65:24)*radians)
    }

    var readyForCanopy:Bool {stage == .formation}

    func intent(for suit:PoweredSuitFlight,aircraft:LeadSnapshot,gate:Vec,gateVelocity:Vec,dt:Float)->JarvisFlightIntent {
        // The aircraft has already integrated this slice; use the gate at the
        // same sample time as the suit, then let both own velocities advance.
        let alignedGate=gate-gateVelocity*dt
        let gap=alignedGate-suit.position
        let distance=simd_length(gap)
        let relativeSpeed=simd_length(suit.body.velocity-gateVelocity)
        let margin=max(fade(42,580,distance),fade(18,135,relativeSpeed))
        let port = -unit(Vec(aircraft.axes.right.x,0,aircraft.axes.right.z),fallback:Vec(1,0,0))
        let offset=gap+(port*90+worldUp*50)*margin
        let range=simd_length(offset)
        let direction=unit(offset,fallback:.zero)
        let closure=min(360,sqrt(2*28*range),range*0.95)
        var velocity=gateVelocity+direction*closure
        if stage == .intercept {
            // Approach the offset station in world space first. Adding the full
            // gate velocity too early can cancel the pilot's entire approach.
            let inbound=max(0,-simd_dot(gateVelocity,direction))
            let marginSpeed=max(0,sqrt(2*48*range)-inbound)
            let approach=min(215,marginSpeed,range*0.10)
            let shortage=max(0,approach-simd_dot(velocity,direction))
            velocity += direction*(shortage*fade(550,1350,distance))
        }
        let facing=unit(velocity,fallback:aircraft.axes.forward)
        let joining=1-fade(25,300,distance)
        let look=unit(facing+(aircraft.axes.forward-facing)*joining,fallback:aircraft.axes.forward)
        return JarvisFlightIntent(velocity:velocity,lookDirection:look)
    }
}
