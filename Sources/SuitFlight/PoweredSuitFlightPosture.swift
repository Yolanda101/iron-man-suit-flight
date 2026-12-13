import simd

/// The visual pose follows the measured flight path and delivered acceleration.
/// It does not rotate momentum or add forces to the flight solver.
struct PoweredSuitFlightPosture: Codable {
    private(set) var pitch:Float=0
    private(set) var roll:Float=0
    private(set) var braking:Float=0
    private(set) var climbing:Float=0
    private(set) var sideLoad: Float = 0
    private var initialized=false

    mutating func advance(_ dt:Float,flight:PoweredSuitFlight,command:PoweredSuitFlight.Command) {
        guard dt.isFinite,dt>0 else {return}
        initialized=true
        let axes=flight.body.axes,velocity=flight.body.velocity
        let speed=simd_length(velocity)
        let along=simd_dot(velocity,axes.forward),up=simd_dot(velocity,axes.up)
        let horizontal=abs(along)
        let flowTilt=atan2(max(0,along),up)
        let travel=fade(8,75,horizontal)
        let forceLean=limit(simd_dot(flight.acceleration,axes.forward)/Atmosphere.gravity,-0.3,0.3)
        let translation=max(0,command.forward)
        let loading = max(0, command.forward) * (1-command.precision) * (0.20+0.16*command.throttle)
        var pitchGoal=limit(flowTilt,0,1.9)*travel+(forceLean*translation+loading)*(1-travel)
        let flow=unit(velocity,fallback:axes.forward)
        let measuredBrake=limit(-simd_dot(flight.acceleration,flow)/24,0,1)*fade(5,25,speed)
        let brakeGoal=command.braking ? fade(2,15,speed) : max(max(0,-command.forward),measuredBrake)
        let climbGoal=limit(velocity.y/55,0,1)
        let response=1-exp(-dt*6)
        braking+=(brakeGoal-braking)*response
        climbing+=(climbGoal-climbing)*response
        // Raise the torso and relax the knees while the jets oppose travel.
        pitchGoal += (-24*radians-pitchGoal)*braking
        if command.verticalOnly {
            pitchGoal = command.verticalDive ? .pi : 0
        } else if command.mode == .landing {
            pitchGoal = -limit(horizontal/42,0,1)*26*radians
        }
        let lateral=simd_dot(flight.acceleration,axes.right)
        let steering = command.strafe*0.6+command.yaw*0.36+command.roll*0.56
        let asymmetry = limit(steering+limit(lateral/28,-0.35,0.35)*abs(steering),-1,1)
        sideLoad += (asymmetry-sideLoad)*response
        let rollGoal=limit(-steering*0.38,-27*radians,27*radians)
        pitch=approach(pitch,pitch+(pitchGoal-pitch)*response,105*radians*dt)
        roll=approach(roll,roll+(rollGoal-roll)*response,90*radians*dt)
    }

    func rotation(flightBlend:Float) -> simd_quatf {
        guard initialized else {return simd_quatf(angle:0,axis:worldUp)}
        let base=limit(flightBlend,0,1) * .pi/2
        return simd_quatf(angle:pitch-base,axis:Vec(1,0,0)) *
            simd_quatf(angle:roll,axis:Vec(0,0,1))
    }
}
