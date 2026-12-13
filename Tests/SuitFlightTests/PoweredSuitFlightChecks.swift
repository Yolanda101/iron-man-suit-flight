import Foundation
import simd
#if !SUIT_CHECKS
import XCTest
@testable import SuitFlight
#endif

final class PoweredSuitFlightChecks: FlightRegression {
    func testGameFlightRegression() { Self.runRegression() }


    static func checkActuatorResponse(_ suit: inout PoweredSuitFlight, to command: PoweredSuitFlight.Command,
                                      targetG: Float, rising: Bool) {
        let step: Float = 1 / 120
        let gravity = Atmosphere(altitude: suit.altitude).gravity
        let standardGravity = Atmosphere.gravity
        let target = targetG * standardGravity
        let targetAxial = (target * target - gravity * gravity).squareRoot()
        let sign: Float = rising ? 1 : -1
        var rates: [Float] = []
        var reachedWithoutOvershoot = true
        let startAxial = suit.propulsiveAcceleration.z
        let startVelocity = suit.body.velocity.z
        for index in 0..<72 {
            let previous = suit.propulsiveAcceleration.z
            suit.advance(step, command: command)
            let rate = sign * (suit.propulsiveAcceleration.z - previous) / (step * standardGravity)
            rates.append(rate)
            reachedWithoutOvershoot = reachedWithoutOvershoot && rate >= -0.001
                && sign * (targetAxial - suit.propulsiveAcceleration.z) >= -0.001
            if index == 0 {
                let determinedForce = (suit.body.velocity.z - startVelocity) / step
                let expectedMean = startAxial + sign * 0.5 * PoweredSuitFlight.jerk * step
                check(abs(determinedForce - expectedMean) < 0.015,
                      "first vacuum step applies the mean thrust impulse to the inertial velocity")
            }
        }
        let label = rising ? "Boost rise" : "Boost fall"
        let analyticalTail = exp(-7 * step / PoweredSuitFlight.actuatorTimeConstant)
        print(String(format: "%@ measured slew %.3f → %.3f → %.3f g/s.",
                     label, rates[0], rates[20], rates[40]))
        check(rates[0] > 15.19 && rates.max()! < 15.201 && rates[20] > rates[40]
              && rates[40] > 0 && abs(rates[35] / rates[28] - analyticalTail) < 0.025
              && reachedWithoutOvershoot && abs(suit.propulsiveG - targetG) < 0.002,
              "\(label) limits the initial slew and relaxes exponentially without overshoot")
    }

    static func checkVacuumSpeed(cruise: PoweredSuitFlight.Command, burst: PoweredSuitFlight.Command) {
        let step: Float = 1 / 60
        let ceiling = PoweredSuitFlight.maximumVacuumSpeed
        for boosts in [false, true] {
            let openingSpeed: Float = boosts ? 9_190 : 8_780
            var flight = PoweredSuitFlight(position: Vec(0, 200_000, 0), yaw: 0,
                                           velocity: Vec(0, 0, openingSpeed))
            var peakSpeed = flight.speed
            for index in 0..<7_200 {
                // Exercise a burst while close to the limit, then sustained
                // drive all the way through the final portion of the taper.
                let active = boosts && index < 480 ? burst : cruise
                flight.advance(step, command: active)
                peakSpeed = max(peakSpeed, flight.speed)
            }
            let label = boosts ? "Boosted" : "Sustained"
            print(String(format: "%@ vacuum approach peaked at %.3f m/s.", label, peakSpeed))
            check(peakSpeed > ceiling - 2 && peakSpeed <= ceiling && abs(flight.altitude - 200_000) < 1,
                  "\(label) horizontal acceleration eases to the 9.2 km/s powered ceiling")
        }

        let position = Vec(0, 200_000, 0)
        let overspeed = Vec(0, 0, 9_350)
        var coast = PoweredSuitFlight(position: position, yaw: 0, velocity: overspeed)
        var turn = PoweredSuitFlight(position: position, yaw: .pi / 2, velocity: overspeed)
        var brake = PoweredSuitFlight(position: position, yaw: .pi, velocity: overspeed)
        for _ in 0..<120 {
            coast.advance(step, command: cruise)
            turn.advance(step, command: cruise)
            brake.advance(step, command: cruise)
        }
        check(simd_distance(coast.body.velocity, overspeed) < 0.02,
              "existing vacuum overspeed coasts without added forward thrust or a velocity clamp")
        check(turn.body.velocity.x > 25 && brake.speed < 9_330,
              "vacuum speed taper preserves lateral and reverse thrust above the powered ceiling")
    }

    static func checkChestAttitudeJet() {
        let step: Float = 1 / 120
        let parkedInSpace = PoweredSuitFlight(position: Vec(0, 200_000, 0), yaw: 0)
        let pull = PoweredSuitFlight.Command(mode: .cruise, pitch: 1)
        let push = PoweredSuitFlight.Command(mode: .cruise, pitch: -1)
        var up = parkedInSpace, down = parkedInSpace
        up.advance(step, command: pull)
        down.advance(step, command: push)
        let initialOpening = up.chestAttitudePower
        check(initialOpening > 0 && initialOpening < 0.15 && down.chestAttitudePower == 0,
              "the single-sided chest jet opens progressively only for the pitch direction it can supply")
        check(up.body.omega.x < 0 && down.body.omega.x > 0 && -up.body.omega.x < 0.9 * down.body.omega.x,
              "the pitch impulse includes the opening valve's actual torque and cannot instantly assume full thrust")
        for _ in 0..<10 { up.advance(step, command: pull) }
        check(up.chestAttitudePower > initialOpening && up.attitudePropulsiveG > 0
              && simd_length(up.body.velocity) < 0.002,
              "the chest and trim jets use drive power to pitch without adding uncommanded translation")
        let beforeRelease = up.chestAttitudePower
        up.advance(step, command: push)
        check(up.chestAttitudePower > 0 && up.chestAttitudePower < beforeRelease,
              "reversing pitch closes the chest valve over time")
        for _ in 0..<120 { up.advance(step, command: push) }
        check(up.chestAttitudePower < 0.001 && up.body.omega.x > 0,
              "reversed pitch continues on the other attitude jets after the chest plume decays")
        for command in [PoweredSuitFlight.Command(), .init(mode: .cruise, yaw: 1), .init(mode: .cruise, roll: 1)] {
            var isolated = parkedInSpace
            for _ in 0..<40 { isolated.advance(step, command: command) }
            let driven = command.roll != 0 || command.yaw != 0
            check(isolated.chestAttitudePower == 0 && (isolated.attitudePropulsiveG > 0) == driven,
                  "only the correct set of attitude jets draws power for hover, pure yaw or pure roll")
        }
        var recovery = parkedInSpace
        recovery.body.orientation = simd_quatf(angle: 0.35, axis: Vec(1,0,0))
        for _ in 0..<8 { recovery.advance(step, command: .init()) }
        check(recovery.chestAttitudePower > 0.1 && recovery.body.omega.x < 0,
              "hover levelling uses the chest jet to recover from a nose-down attitude without manual pitch")
        for _ in 0..<360 { recovery.advance(step, command: .init()) }
        check(recovery.chestAttitudePower < 0.001 && simd_dot(recovery.body.axes.up, worldUp) > 0.999,
              "the chest plume extinguishes as the hover controller settles")
    }

    private static func runRegression() {
        checkChestAttitudeJet()
        let step: Float = 1 / 60
        let cruise = PoweredSuitFlight.Command(mode: .cruise, throttle: 1)
        var suit = PoweredSuitFlight(position: Vec(0, 18_000, 0), yaw: 0)
        var peakMach: Float = 0
        var peakSlew: Float = 0
        var peakNetG: Float = 0
        for _ in 0..<7_200 {
            let previous = suit.propulsiveAcceleration
            suit.advance(step, command: cruise)
            let slew = simd_distance(previous, suit.propulsiveAcceleration) / (Atmosphere.gravity * step)
            peakSlew = max(peakSlew, slew)
            peakMach = max(peakMach, suit.mach ?? 0)
            peakNetG = max(peakNetG, suit.longitudinalAccelerationG)
        }
        print(String(format: "Atmospheric peak Mach %.5f, net longitudinal acceleration %.5f g, thrust slew %.5f g/s.",
                     peakMach, peakNetG, peakSlew))
        check(peakMach >= 10.99 && peakMach <= 11.001 && abs(suit.altitude - 18_000) < 1,
              "level full throttle converges on Mach 11 in the stratosphere")
        check(peakNetG >= 5.19 && peakNetG <= 5.206,
              "5.2 g limits net acceleration along the measured air path")
        check(peakSlew > 15.19 && peakSlew < 15.201,
              "propulsion respects the 15.2 g/s vector slew")

        var space = PoweredSuitFlight(position: Vec(0, 200_000, 0), yaw: 0)
        for _ in 0..<120 { space.advance(step, command: cruise) }
        check(abs(space.propulsiveG - 2) < 0.002 && space.mach == nil,
              "vacuum sustains 2 g of propulsion without reporting Mach")
        var burst = cruise
        burst.boost = true
        var actuator = space
        checkActuatorResponse(&actuator, to: burst, targetG: 4, rising: true)
        checkActuatorResponse(&actuator, to: cruise, targetG: 2, rising: false)
        checkVacuumSpeed(cruise: cruise, burst: burst)

        var peakBoostG: Float = 0
        for _ in 0..<480 {
            let previous = space.propulsiveAcceleration
            space.advance(step, command: burst)
            peakBoostG = max(peakBoostG, space.propulsiveG)
            let slew = simd_distance(previous, space.propulsiveAcceleration) / (Atmosphere.gravity * step)
            peakSlew = max(slew, peakSlew)
        }
        check(abs(peakBoostG - 4) < 0.002 && space.boostRemaining < 0.001 && peakSlew < 15.201,
              "vacuum burst reaches 4 g with an eight-second budget and the normal slew limit")
        for _ in 0..<840 { space.advance(step, command: burst) }
        check(!space.boostActive && space.boostRemaining == 0 && abs(space.propulsiveG - 2) < 0.002,
              "holding boost after depletion leaves the suit at sustained thrust")
        for _ in 0..<719 { space.advance(step, command: cruise) }
        check(space.boostRemaining == 0 && space.boostRechargeRemaining > 0,
              "boost cannot be rearmed before the full release interval")
        space.advance(step, command: cruise)
        check(space.boostRemaining == 8 && space.boostRechargeRemaining == 0,
              "twelve seconds of release fully replenishes the vacuum burst")
        space.advance(step, command: burst)
        check(space.boostActive && space.boostRemaining < 8,
              "a recharged boost command starts a new burst")

        var apex = PoweredSuitFlight(position: Vec(0, 399_900, 0), yaw: 0, velocity: Vec(0, 60, 0))
        apex.body.orientation = simd_quatf(angle: -.pi / 2, axis: Vec(1, 0, 0))
        var crossed = false
        var greatestAltitude = apex.altitude
        var firstCrossingSpeed: Float = 0
        var peakUpwardThrustAboveCutoff: Float = 0
        for _ in 0..<1_500 {
            apex.advance(step, command: cruise)
            greatestAltitude = max(greatestAltitude, apex.altitude)
            if apex.altitude > PoweredSuitFlight.ceiling {
                if !crossed { firstCrossingSpeed = apex.verticalSpeed }
                crossed = true
                peakUpwardThrustAboveCutoff = max(peakUpwardThrustAboveCutoff, apex.propulsiveAcceleration.y)
            }
        }
        print(String(format: "Apex %.2f m, cutoff crossing at %.2f m/s upward.", greatestAltitude, firstCrossingSpeed))
        check(crossed && firstCrossingSpeed > 40 && greatestAltitude > 400_050 && apex.altitude < 400_000,
              "upward momentum carries the suit beyond 400 km and gravity returns it")
        check(peakUpwardThrustAboveCutoff < 0.001,
              "upward powered acceleration is zero above the climb cutoff")

        var steer = PoweredSuitFlight(position: Vec(0, 400_200, 0), yaw: 0)
        for _ in 0..<120 {
            steer.advance(step, command: .init(yaw: 1, climb: 1, strafe: 1))
        }
        check(steer.altitude < 400_200 && simd_length(Vec(steer.position.x, 0, steer.position.z)) > 10
              && steer.body.axes.forward.z < 0.4 && steer.propulsiveAcceleration.y == 0,
              "vacuum hover can steer and yaw above the powered cutoff while gravity returns the suit")
        let previous = steer.position
        for _ in 0..<120 {
            steer.advance(step, command: .init(mode: .cruise, throttle: 1, roll: 0.6, boost: true))
        }
        let displacement = steer.position - previous
        check(steer.altitude < previous.y && simd_length(Vec(displacement.x, 0, displacement.z)) > 10
              && abs(steer.body.axes.right.y) > 0.3,
              "vacuum cruise preserves heading thrust and roll authority above the powered cutoff")

        var coast = PoweredSuitFlight(position: Vec(0, 200_000, 0), yaw: 0, velocity: Vec(0, 0, 5_000))
        for _ in 0..<120 { coast.advance(step, command: .init(mode: .cruise), wind: Vec(80, 0, 0)) }
        check(abs(coast.speed - 5_000) < 0.1 && coast.mach == nil,
              "vacuum coast has no Mach governor, aerodynamic drag or atmospheric wind drift")

        var hover = PoweredSuitFlight(position: Vec(0, 3, 0), yaw: 0)
        hover.body.orientation = simd_quatf(ix: 0, iy: 0, iz: 1, r: 0)
        for _ in 0..<240 { hover.advance(step, command: .init()) }
        check(simd_dot(hover.body.axes.up, worldUp) > 0.995 && abs(hover.altitude - 3) < 0.1,
              "inverted hover recovers through torque without losing height")

        let landing = PoweredSuitFlight.Command(mode: .landing, landingSurface: 2)
        for _ in 0..<240 where hover.altitude > 2.35 { hover.advance(step, command: landing) }
        check(hover.altitude <= 2.35 && hover.verticalSpeed < -0.05 && hover.verticalSpeed > -1.3,
              "landing command reduces vertical speed before the owning mode handles contact")

        var movingApproach = PoweredSuitFlight(position: Vec(0, 80, 0), yaw: 0)
        let deckMotion = Vec(5, 0, -12)
        let movingLanding = PoweredSuitFlight.Command(mode: .landing, landingSurface: 20, landingVelocity: deckMotion)
        for _ in 0..<240 { movingApproach.advance(step, command: movingLanding) }
        let relativeVelocity = movingApproach.body.velocity - deckMotion
        check(simd_length(Vec(relativeVelocity.x, 0, relativeVelocity.z)) < 0.05
              && abs(relativeVelocity.y + 5) < 0.05,
              "landing assist cancels velocity relative to a moving deck")
    }
}
