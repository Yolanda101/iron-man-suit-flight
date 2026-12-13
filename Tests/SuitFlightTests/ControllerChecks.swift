import Foundation
import simd
#if !SUIT_CHECKS
import XCTest
@testable import SuitFlight
#endif

/// Host-facing controls and the flight/animation boundary.
final class ControllerChecks: FlightRegression {
    private static let dt: Float = 1 / 60
    private static let identity = simd_quatf(angle: 0, axis: Vec(0, 1, 0))

    func testController() {
        Self.controls()
        Self.landing()
        Self.rendezvous()
        Self.outlets()
    }

    private static func controls() {
        for aid in [false, true] {
            for direction: Float in [-1, 1] {
                var turn = FlightController()
                let q = turn.step(.init(turn: direction, assisted: aid), dt: 1)
                check(q.orientation.act(Vec(0, 0, 1)).x * direction > 0.5, "Q/E change heading in opposite directions")
                var moving = FlightController(position: Vec(0, 1000, 0), velocity: Vec(0, 0, 140))
                let vertical = moving.step(.init(lift: direction, assisted: aid), dt: 1)
                check(vertical.velocity.y * direction > 20 && abs(vertical.velocity.z - 140) < 3,
                      "U/J change altitude without cancelling the forward velocity")
            }
            var controller = FlightController()
            let start = controller.step(.init(forward: 1, assisted: aid), dt: 1)
            let fast = controller.step(.init(forward: 1, assisted: aid), dt: 1)
            let braking = controller.step(.init(brake: true, assisted: aid), dt: 1)
            check(start.speed > 10 && fast.speed > start.speed && braking.speed < fast.speed,
                  "W builds speed, X brakes")
            check(braking.braking > 0 && braking.charge < 1 && braking.charge > 0,
                  "measured brake animation and reactor consumption")
            let stop = controller.step(.init(assisted: aid), dt: 0)
            check(stop.position == braking.position && stop.charge == braking.charge, "paused step costs no energy")
        }

        var controller = FlightController()
        for step: Float in [-1, .nan, .infinity, 2] {
            let state = controller.step(.init(forward: 1), dt: step)
            check(state.position == Vec(0, 120, 0) && state.charge == 1, "ignore invalid duration")
        }
        let valid = controller.step(.init(forward: .nan, roll: .infinity), dt: dt)
        check(valid.velocity.isFiniteVector, "bad input does not poison the integrator")
        var space = FlightController(position: Vec(0, 201_000, 0), velocity: Vec(0, 0, 500))
        let free = space.step(.init(), dt: 1)
        check(free.mach == nil && abs(free.velocity.z - 500) < 0.01 && free.velocity.y < 0,
              "vacuum coasting preserves horizontal speed while gravity acts")
    }

    private static func landing() {
        let motion = Vec(10, 0, 5)
        let deck = LandingSurface(height: 5, velocity: motion)
        var pilot = FlightController(position: Vec(0, 20, 0), velocity: motion)
        for _ in 0..<15 { pilot.step(.init(landing: true), dt: 1, surface: deck) }
        let landed = pilot.state
        check(landed.mode == .landed && landed.velocity == motion && landed.position.y == deck.height,
              "touch down relative to a moving deck")
        let lift = pilot.step(.init(lift: 1), dt: dt, surface: deck)
        let dx = lift.position.x - landed.position.x
        check(lift.mode != .landed && abs(dx - motion.x * dt) < 0.01,
              "a deck lift-off integrates horizontal motion exactly once")
        let up = pilot.step(.init(lift: 1), dt: 1, surface: deck)
        check(up.position.y > deck.height + 4 && up.velocity.y > 0, "take off again")
        var empty = FlightController(position: Vec(0, 10, 0), velocity: Vec(0, -30, 0), charge: 0)
        let crash = empty.step(.init(lift: 1), dt: 1)
        check(crash.mode == .impact && crash.position.y == 0 && crash.thrustG == 0,
              "no thrust from an empty reactor")
        check(!empty.takeOff() && !empty.recall(host(1)), "an impact ends the flight")
        var battery = FlightController(charge: 0.6)
        let amount = battery.recharge(by: 1)
        check(abs(amount - 0.4) < 0.0001 && battery.recharge(by: -1) == 0 && battery.state.charge == 1,
              "return only accepted charge")
    }

    private static func host(_ time: Float, canBoard: Bool = true) -> LeadSnapshot {
        let point = Vec(0, 1000, time * 170)
        return LeadSnapshot(position: point, velocity: Vec(0, 0, 170), orientation: identity,
                            gate: point + Vec(0, 2, 0), canBoard: canBoard)
    }

    private static func rendezvous() {
        for z: Float in [-3000, 3000] {
            var pilot = FlightController(position: Vec(0, 1000, z))
            check(pilot.recall(host(0)), "accept a valid moving lead")
            var continuous = true
            var matched = false
            var previous = pilot.state.position
            for i in 1...2400 {
                let lead = host(Float(i) * dt)
                let frame = pilot.step(.init(), dt: dt, lead: lead)
                continuous = continuous && simd_distance(frame.position, previous) < 12 && frame.leadGuidance != nil
                previous = frame.position
                if i == 180 {
                    check(abs(frame.position.z - z) > 100, "suit participates in closing instead of waiting")
                }
                if frame.readyToBoard {
                    matched = true
                    check(simd_distance(frame.position, lead.gate) < 0.8 &&
                          simd_distance(frame.velocity, lead.gateVelocity) < 2.4,
                          "boarding requires both position and velocity match")
                    let next = pilot.step(.init(), dt: dt, lead: host(Float(i+1)*dt, canBoard: false))
                    check(!next.readyToBoard && next.matchingLead, "closed canopy rejects boarding")
                    break
                }
            }
            check(continuous && simd_distance(pilot.state.position, host(0).position) > 100,
                  "finite continuous approach and live host instructions")
            check(matched, "converge within the time bound")
            let manual = pilot.step(.init(turn: 1), dt: dt, lead: host(41))
            check(!manual.matchingLead && !manual.readyToBoard && manual.leadGuidance == nil,
                  "manual input takes priority over recall")
            _ = pilot.recall(host(42))
            check(!pilot.step(.init(), dt: dt).matchingLead, "missing host releases recall")
        }
    }

    private static func outlets() {
        let soles = [-0.1, 0.1].map { value in
            FlightOutlet(site: .sole, offset: Vec(Float(value), 0, 0), exhaust: -worldUp)
        }
        var pilot = FlightController()
        let ports = pilot.step(.init(), dt: dt, outlets: soles)
        check(ports.jets.count == 2 && ports.jets.allSatisfy { $0.newtons > 0 },
              "two working soles produce two outputs")
        let aggregate = pilot.step(.init(), dt: dt)
        check(aggregate.jets.isEmpty && aggregate.thrustG > 0, "dropping animated outlets clears the old commands")
        let invalid = FlightOutlet(site: .sole, offset: .zero, exhaust: .zero)
        let off = pilot.step(.init(), dt: dt, outlets: [invalid])
        check(off.jets.count == 1 && off.jets[0].newtons == 0 && off.thrustG == 0,
              "an invalid socket stays indexed and disabled")
        let chest = FlightOutlet(site: .chest, offset: worldUp, exhaust: Vec(0, 0, 1), availability: 0)
        let force = PoweredSuitThrustAllocation.solve([chest.pose], centre: .zero,
            force: .zero, torque: .zero, budget: 500, chest: 100)
        check(force.totalForce == 0 && force.torque == .zero, "a disabled chest outlet contributes no impulse")
    }
}
