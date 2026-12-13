import Foundation
import simd
#if !SUIT_CHECKS
import XCTest
@testable import SuitFlight
#endif

final class JarvisFlightChecks: FlightRegression {
    typealias Command = PoweredSuitFlight.Command
    static let dt: Float = 1/60
    static let ground = PoweredSuitSurface(height:0,velocity:.zero,medium:.land)

    func testGameFlightRegression() { Self.runRegression() }


    struct Trial {
        var assist = JarvisFlightAssist()
        var flight: PoweredSuitFlight
        var charge: Float = 1

        mutating func step(_ input: Command, dt: Float = JarvisFlightChecks.dt,
                           surface: PoweredSuitSurface = JarvisFlightChecks.ground,
                           terrain: (Vec) -> Float = { _ in 0 }) {
            let command = assist.guide(input,flight:flight,charge:charge,surface:surface,dt:dt,heightAhead:terrain)
            flight.advance(dt,command:command)
        }

        mutating func run(_ seconds: Float, _ command: Command, dt: Float = JarvisFlightChecks.dt,
                          surface: PoweredSuitSurface = JarvisFlightChecks.ground) {
            for _ in 0..<Int((seconds/dt).rounded()) {step(command,dt:dt,surface:surface)}
        }
    }

    static func movingHover(_ step: Float) -> PoweredSuitFlight {
        let deck=PoweredSuitSurface(height:15,velocity:Vec(0,0,8),medium:.structure)
        var trial=Trial(flight:PoweredSuitFlight(position:Vec(0,32,0),yaw:0,velocity:deck.velocity))
        trial.run(2,.init(mode:.hover),dt:step,surface:deck)
        check(abs(trial.flight.position.z-16)<0.7 && abs(trial.flight.altitude-32)<0.3,
              "hands-off hover follows the moving deck at \(Int((1/step).rounded())) Hz")
        trial.run(2,.init(mode:.hover,strafe:1),dt:step,surface:deck)
        let released=trial.flight.position
        trial.run(5,.init(mode:.hover),dt:step,surface:deck)
        let anchor=trial.flight.position
        trial.run(2,.init(mode:.hover),dt:step,surface:deck)
        check(released.x>15 && anchor.x>=released.x && abs(trial.flight.position.x-anchor.x)<0.7 &&
              simd_length(trial.flight.body.velocity-deck.velocity)<0.6,
              "releasing strafe brakes first and retains the new deck-relative station")
        return trial.flight
    }

    static func cruiseAndTerrain() {
        let initial=PoweredSuitFlight(position:Vec(0,12_000,0),yaw:0,velocity:Vec(0,0,230))
        var trial=Trial(flight:initial)
        trial.flight.body.orientation=simd_quatf(angle:0.72,axis:Vec(0,0,1))
        var gentle=trial
        trial.run(3,.init(mode:.cruise,throttle:1))
        gentle.run(3,.init(mode:.cruise,throttle:0.3))
        check(trial.flight.speed>260 && trial.flight.speed>gentle.flight.speed+30,
              "full cruise throttle produces greater integrated acceleration than partial throttle")
        check(trial.flight.body.axes.up.y>0.98 && abs(trial.flight.altitude-initial.altitude)<6,
              "neutral cruise levels a banked suit and maintains its captured altitude")

        func ridge(_ point: Vec) -> Float {min(72,max(0,(point.z-190)*0.22))}
        var climb=Trial(flight:PoweredSuitFlight(position:Vec(0,44,0),yaw:0,velocity:Vec(0,0,140)))
        var earlyRise=false, clearance:Float=1000
        for _ in 0..<230 {
            let position=climb.flight.position
            let surface=PoweredSuitSurface(height:ridge(position),velocity:.zero,medium:.land)
            climb.step(.init(mode:.cruise,throttle:0.24),surface:surface,terrain:ridge)
            if ridge(climb.flight.position)<20 && climb.flight.verticalSpeed>1 {earlyRise=true}
            clearance=min(clearance,climb.flight.altitude-ridge(climb.flight.position))
        }
        check(earlyRise && climb.flight.position.z>530 && clearance>1 &&
              climb.flight.altitude>72,"look-ahead initiates a climb early enough to clear a rising ridge")
    }


    static func vacuum() {
        let start=PoweredSuitFlight(position:Vec(0,160_000,0),yaw:0,velocity:Vec(180,0,360))
        var trial=Trial(flight:start)
        trial.run(2,.init(mode:.cruise,throttle:0,boost:true))
        let first=trial.flight.body.velocity
        trial.run(1,.init(mode:.cruise,throttle:0,boost:true))
        let second=trial.flight.body.velocity
        let g=Atmosphere(altitude:trial.flight.altitude).gravity
        check(!trial.flight.boostActive && trial.flight.propulsiveG < 0.01 &&
              abs(second.x-first.x)<0.1 && abs(second.z-first.z)<0.1 &&
              abs((second.y-first.y)+g)<0.4,"zero-throttle vacuum coast retains lateral inertia and follows gravity")
        trial.run(2,.init(mode:.cruise,throttle:1))
        check(!trial.flight.boostActive && abs(trial.flight.propulsiveG-2)<0.04,"vacuum drive sustains two g without automatic boost")
        trial.run(1,.init(mode:.cruise,throttle:1,boost:true))
        check(trial.flight.boostActive && abs(trial.flight.propulsiveG-4)<0.08 &&
              trial.flight.boostRemaining<PoweredSuitFlight.boostDuration,"explicit manual boost reaches four g and spends the boost reserve")
        trial.charge=0.03
        trial.run(2,.init(mode:.cruise,throttle:1,boost:true))
        check(!trial.flight.boostActive && trial.flight.propulsiveG>0.4 && trial.flight.propulsiveG<1.8,
              "low energy denies boost and reduces sustained thrust")

    }

    private static func runRegression() {
        let slow=movingHover(1/30), fast=movingHover(1/120)
        check(simd_distance(slow.position,fast.position)<0.8 &&
              simd_distance(slow.body.velocity,fast.body.velocity)<0.35,
              "30 and 120 Hz converge on the same deck-relative hover station")
        cruiseAndTerrain()
        vacuum()
    }
}
