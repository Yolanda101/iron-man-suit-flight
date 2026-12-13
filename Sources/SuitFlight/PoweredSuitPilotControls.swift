import simd

/// Blends the two control laws around the same continuous input axes.
struct PoweredSuitPilotControls: Codable {
    private(set) var transition: Float = 0
    private(set) var precision: Float = 0
    private var movementHeld: Float = 0
    private var initialized = false
    private(set) var pilotBraking = false
    var verticalControl = PoweredSuitVerticalControl()
    // Optional so pre-trim saves resume with the current motion as reference.
    var handling: PoweredSuitHandling?
    private var stopRequested: Bool?
    private var hasThrottleInput: Bool?
    var stopping: Bool {stopRequested == true}

    mutating func stop() {
        stopRequested=true
    }

    mutating func power(_ current:Float,forward:Float,dt:Float,inVacuum:Bool)->Float {
        if forward != 0 {
            hasThrottleInput=true
            return limit(current+forward*dt*0.65,0,1)
        }
        // A preset space burn can run until the pilot moves the throttle.
        // Releasing a manual burn must always return to inertial flight.
        let preset=inVacuum && hasThrottleInput != true
        hasThrottleInput=nil
        return preset ? current:0
    }

    mutating func advance(_ dt: Float, flight: PoweredSuitFlight, surface: PoweredSuitSurface,
                          movement: Bool, cruiseRequested: Bool, reverseHeld: Bool, autonomousBrake: Bool) {
        let weight=PoweredSuitLanding.deckWeight(surface:surface,altitude:flight.altitude)
        let velocity = flight.body.velocity - surface.velocity*weight
        let horizontalSpeed = hypot(velocity.x, velocity.z)
        if movement || (horizontalSpeed<0.8 && abs(velocity.y)<0.6) {stopRequested=nil}
        let ahead=simd_dot(Vec(velocity.x,0,velocity.z),flight.body.axes.forward)
        pilotBraking = reverseHeld && (pilotBraking || (cruiseRequested && horizontalSpeed > 18) || ahead>4)
        let braking = pilotBraking || autonomousBrake || stopping
        let cruise = cruiseRequested && !braking ? fade(35, 105, horizontalSpeed) : 0
        transition = initialized ? approach(transition, cruise, dt * (braking ? 2.8 : 1.3)) : cruise
        initialized = true
        movementHeld = movement ? min(1.8, movementHeld + dt) : 0
        let near = 1 - fade(2, 24, flight.altitude - surface.height)
        let slow = 1 - fade(4, 24, horizontalSpeed)
        precision = near * slow * (1 - fade(0.22, 1.45, movementHeld))
    }
}
