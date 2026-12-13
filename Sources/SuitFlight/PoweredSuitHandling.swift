import simd

/// Manual flight references. Changing a reference never edits a pose, velocity,
/// or jet force. The same actuators and rigid body fly each requested motion.
struct PoweredSuitHandling: Codable {
    private var yawHeld:Float=0
    private var rollHeld:Float=0
    private var liftHeld:Float=0
    private var travelHeld:Float=0
    private var desiredHeading:Float?
    private var desiredSpeed:Float?
    private var altitude:Float?
    private var arresting=false

    private static func duration(_ current:Float,_ input:Float,_ dt:Float)->Float {
        if input==0 {return 0}
        return (input>0 ? 1:-1)*min(3,(current*input>0 ? abs(current):0)+dt)
    }

    mutating func shape(_ command:inout PoweredSuitFlight.Command,flight:PoweredSuitFlight,
                        dt:Float,assisted:Bool) {
        let velocity=flight.body.velocity-command.landingVelocity
        let speed=hypot(velocity.x,velocity.z)
        if flight.inVacuum {
            // In space the pilot turns the body without steering momentum.
            // Translation, coast and boost remain with the vacuum controller.
            _=steer(&command,flight:flight,speed:speed,dt:dt,assisted:false)
            if command.mode == .cruise && !command.braking && !command.verticalOnly {
                let available=flight.availableThrustG(boost:command.boost)*Atmosphere.gravity
                command.assistance = .thrust(flight.body.axes.forward*(available*command.throttle))
            }
            desiredSpeed=nil
            altitude=nil
            liftHeld=0
            travelHeld=0
            arresting=false
            return
        }
        let previousLift=liftHeld
        liftHeld=Self.duration(liftHeld,command.verticalOnly ? command.climb:0,dt)
        travelHeld=Self.duration(travelHeld,command.forward != 0 ? command.forward:command.strafe,dt)
        if command.climb != 0 || command.forward != 0 || command.strafe != 0 || command.roll != 0 {
            arresting=false
        } else if previousLift != 0 && velocity.y>22 &&
                    velocity.y+pow(max(0,flight.acceleration.y),2)/(2*PoweredSuitFlight.jerk)>35 {
            arresting=true
        }
        if velocity.y<22 {arresting=false}
        if arresting {
            command.verticalOnly=true
            command.verticalDive=true
            command.arrestClimb=true
            command.mode = .hover
        } else if command.verticalOnly {
            // A tap translates a short distance. A sustained input still gets
            // the entire vertical envelope, including the powered dive.
            command.verticalShare=0.075+0.925*fade(0.42,0.72,abs(liftHeld))
            if abs(liftHeld)<0.38 && velocity.y<15 {command.verticalDive=false}
        }
        if command.mode == .hover && !command.verticalOnly {
            // The moving-deck approach already tapers stick travel.
            let gain=1-0.82*(1-command.precision)*(1-fade(0.18,0.62,abs(travelHeld)))
            command.forward *= gain
            command.strafe *= gain
        }
        let rate=steer(&command,flight:flight,speed:speed,dt:dt,assisted:assisted)
        guard command.mode == .cruise && !command.verticalOnly else {
            if command.verticalOnly || command.climb != 0 {altitude=nil}
            else if !assisted {
                if altitude == nil && abs(velocity.y)<0.6 {altitude=flight.altitude}
                command.hoverTrim=limit(((altitude ?? flight.altitude)-flight.altitude)*0.72,-8,8)
            }
            desiredSpeed=nil
            return
        }
        cruise(&command,flight:flight,velocity:velocity,speed:speed,turnRate:rate,dt:dt)
    }

    /// Q/E turn about the horizon, even when the body is banked. Ramp up from
    /// a trim input and limit course change to what the lateral jets can follow.
    private mutating func steer(_ command:inout PoweredSuitFlight.Command,flight:PoweredSuitFlight,
                                speed:Float,dt:Float,assisted:Bool)->Float {
        let body=flight.body,axes=body.axes
        let heading=atan2(axes.forward.x,axes.forward.z)
        let bank=atan2(-axes.right.y,axes.up.y)
        let pitch=asin(limit(axes.forward.y,-1,1))
        let turn=command.yaw
        let blend=command.verticalOnly ? 0:command.transition ?? 0
        let roll=command.roll*blend
        yawHeld=Self.duration(yawHeld,turn,dt)
        rollHeld=Self.duration(rollHeld,roll,dt)
        let rateLimit=flight.inVacuum ? 1.35:min(1.76,54/max(1,speed))
        let yawGain=0.28+0.72*fade(0.09,0.46,abs(yawHeld))
        let coordinated=assisted && turn == 0 && roll != 0 ? sin(bank)*0.55:0
        let rate=(turn*yawGain+coordinated)*rateLimit
        let goal=desiredHeading ?? heading
        let error=limit(angleDelta(heading,goal)+rate*dt,-0.25,0.25)
        desiredHeading=wrapAngle(heading+error)
        let yawRate=limit(rate+error*4.5,-1.9,1.9)
        let targetBank=roll*0.9
        let bankRate=abs(rollHeld)>0.8 ? roll*2.9:limit(angleDelta(bank,targetBank)*4,-2.7,2.7)
        let targetPitch=command.climb*blend*atan2(20+min(130,0.3*speed),max(32,speed))
        let pitchRate=flight.inVacuum && !command.verticalOnly && command.mode == .cruise
            ? command.pitch*2.3:limit((targetPitch-pitch)*3.8,-1.9,1.9)
        let right=unit(simd_cross(worldUp,axes.forward),fallback:axes.right)
        let worldRate=worldUp*yawRate-right*pitchRate-axes.forward*bankRate
        command.pilotRates=body.orientation.inverse.act(worldRate)
        command.yaw=turn*yawGain
        return rate
    }

    private mutating func cruise(_ command:inout PoweredSuitFlight.Command,flight:PoweredSuitFlight,
                                 velocity:Vec,speed:Float,turnRate:Float,dt:Float) {
        let course=desiredHeading ?? atan2(velocity.x,velocity.z)
        let forward=direction(course,0)
        let right=simd_cross(worldUp,forward)
        let along=simd_dot(velocity,forward)
        let cross=simd_dot(velocity,right)
        let axial:Float
        if command.braking {
            desiredSpeed=max(0,min(speed,desiredSpeed ?? speed)-34*dt)
            axial = -85
        } else if command.forward>0 {
            desiredSpeed=nil
            axial=min(52,12+65*command.throttle)
        } else {
            let target=desiredSpeed ?? speed
            desiredSpeed=target
            axial=limit((target-along)*1.6,-45,42)
        }
        let side=limit((command.hoverLateralSpeed-cross)*1.45+turnRate*speed*0.78,-65,65)
        let climb:Float
        if command.climb != 0 {
            altitude=nil
            climb=command.climb*(20+min(130,speed*0.30)*(command.transition ?? 1))
        } else {
            if altitude == nil && abs(velocity.y)<1 {altitude=flight.altitude}
            climb=limit(((altitude ?? flight.altitude)-flight.altitude)*0.8,-30,30)
        }
        let vertical=limit((climb-velocity.y)*1.9,-72,78)
        let horizontal=Vec(velocity.x,0,velocity.z)
        let planar=command.braking ? unit(horizontal,fallback:.zero)*axial:forward*axial+right*side
        command.assistance = .acceleration(planar+worldUp*vertical)
    }
}
