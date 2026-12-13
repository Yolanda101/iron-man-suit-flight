import simd

/// Direct vertical flight gives the translation budget to one world axis.
/// A powered dive returns feet-first with enough height to catch its speed.
struct PoweredSuitVerticalControl: Codable {
    private enum Descent: Codable { case idle, powered, approach }
    private var descent = Descent.idle

    mutating func update(descending: Bool, clearance: Float, verticalSpeed: Float,
                         thrust: Float, gravity: Float) -> Bool {
        guard descending else {descent = .idle; return false}
        let recoveryDistance=Self.recoveryDistance(verticalSpeed,thrust:thrust,gravity:gravity)
        if descent == .idle {
            descent = clearance>max(220,recoveryDistance+75) ? .powered:.approach
        } else if descent == .powered && clearance<=recoveryDistance {
            descent = .approach
        }
        return descent == .powered
    }

    private static func recoveryDistance(_ verticalSpeed: Float, thrust: Float, gravity: Float) -> Float {
        let speed=max(0,-verticalSpeed)
        let deceleration=max(2,0.65*thrust-gravity)
        // A half-turn, the thrust response and controlled braking all require height.
        return 30+speed*2.8+speed*speed/(2*deceleration)
    }

    static func thrust(command: PoweredSuitFlight.Command, altitude: Float, velocity: Vec,
                       verticalDrag: Float, gravity: Float, budget: Float) -> Vec {
        let soles=command.nozzles.filter {$0.role == .sole}
        let alignment = soles.isEmpty ? (command.verticalDive ? Float(-1):1) :
            -soles.reduce(Float(0)) {$0+$1.normal.y}/Float(soles.count)
        let upright=fade(0.78,0.95,alignment)
        let relative=velocity-command.landingVelocity
        if command.arrestClimb {
            // Let the remaining impulse decay while returning boots-down.
            let braking=limit((relative.y-16)*1.55,0,min(76,budget))
            return -worldUp*(braking*fade(0.73,0.94,-alignment))
        }
        if command.climb>0 {
            let hold=limit(gravity-verticalDrag,0,budget)
            // The hands can carry a small climb request while the boots are
            // still trailing behind. Dropping lift until the body is vertical
            // would turn a short U input in cruise into a descent.
            let trim=command.cruisingLift ? min(budget,hold+12):0
            return worldUp*max(trim,(hold+(budget-hold)*command.verticalShare)*upright)
        }
        let clearance=max(0,altitude-(command.landingSurface ?? (altitude-10_000)))
        if command.verticalDive {
            let available=clearance-recoveryDistance(relative.y,thrust:budget,gravity:gravity)
            let taper=fade(0,max(90,-relative.y*1.25),available)
            return -worldUp*(budget*fade(0.73,0.94,-alignment)*taper)
        }

        let farBrake=max(2,min(24,0.65*budget-gravity))
        let nearBrake=min(farBrake,4)
        let forwardSpeed=hypot(relative.x,relative.z)
        let clearanceForMotion=(1-fade(1.5,35,clearance))*fade(5,18,forwardSpeed)*10
        let stoppingHeight=max(0,clearance-clearanceForMotion-0.35)
        let terminal=clearanceForMotion>clearance ? Float(0):0.75
        // Integrate the braking profile over the remaining height so the
        // terminal speed stays reachable while the reference slows down.
        let brakeMix=limit((stoppingHeight-20)/45,0,1)
        let distanceOverRamp=22.5*brakeMix*brakeMix+max(0,stoppingHeight-65)
        let work=nearBrake*stoppingHeight+(farBrake-nearBrake)*distanceOverRamp
        let descent=sqrt(terminal*terminal+2*work)
        let deceleration=nearBrake+(farBrake-nearBrake)*brakeMix
        let approachBrake=fade(max(0,descent-max(2,descent*0.12)),max(0.1,descent),-relative.y)
        let feedForward=deceleration*approachBrake*fade(1.1,3,descent)
        let correction=(-descent-relative.y)*2.5+feedForward
        let supported=limit(gravity+correction-verticalDrag,0,budget)
        let trim=limit(gravity-verticalDrag+(-3-relative.y)*2.8,0,budget)
        let limited=trim+(supported-trim)*command.verticalShare
        return worldUp*(max(limited,supported)*upright)
    }
}
