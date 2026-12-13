import Foundation
import simd
#if !SUIT_CHECKS
import XCTest
@testable import SuitFlight
#endif

final class RigidBodyChecks: FlightRegression {
    func testGameFlightRegression() { Self.runRegression() }

    private static func runRegression() {
        let basis=Basis(yaw:0,pitch:0,bank:0)
        let mass=RigidBody6DOF.Mass(kilograms:10,inertia:simd_float3x3(diagonal:Vec(20,30,40)))
        var free=RigidBody6DOF(axes:basis,velocity:Vec(200,0,0),omega:Vec(0.8,1.3,0.5))
        let momentum=free.orientation.act(mass.inertia*free.omega)
        let energy=simd_dot(free.omega,mass.inertia*free.omega)*0.5
        var position=Vec.zero
        for _ in 0..<1200 {free.step(1/120,mass:mass){_ in .init(force:.zero,torque:.zero)};position+=free.displacement}
        check(simd_distance(free.velocity,Vec(200,0,0))<0.0001 && abs(position.x-2000)<0.1,"force-free body preserves linear momentum and coasts")
        check(simd_distance(momentum,free.orientation.act(mass.inertia*free.omega))<0.02,"asymmetric torque-free body preserves world angular momentum")
        let finalEnergy=simd_dot(free.omega,mass.inertia*free.omega)*0.5
        check(abs(finalEnergy-energy)/energy<0.002,"gyroscopic precession preserves rotational kinetic energy")
        check(abs(simd_length(free.orientation.vector)-1)<0.00001,"quaternion stays normalized through unrestricted rotations")
        var drop=RigidBody6DOF(axes:basis,velocity:.zero);var displacement=Vec.zero
        for _ in 0..<120 {drop.step(1/120,mass:mass){_ in .init(force:Vec(0,-98.0665,0),torque:.zero)};displacement+=drop.displacement}
        check(abs(drop.velocity.y+9.80665)<0.001 && abs(displacement.y+4.903325)<0.001,"free fall has correct velocity and displacement with no speed floor")
        var driven=RigidBody6DOF(axes:basis,velocity:.zero)
        for _ in 0..<120 {driven.step(1/120,mass:mass){_ in .init(force:Vec(20,0,0),torque:Vec(0,30,0))}}
        check(abs(driven.velocity.x-2)<0.001 && abs(driven.omega.y-1)<0.001,"force and torque produce mass- and inertia-dependent acceleration")
        let heavy=RigidBody6DOF.Mass(kilograms:20,inertia:simd_float3x3(diagonal:Vec(40,60,80)))
        var loaded=RigidBody6DOF(axes:basis,velocity:.zero)
        for _ in 0..<120 {loaded.step(1/120,mass:heavy){_ in .init(force:Vec(20,0,0),torque:Vec(0,30,0))}}
        check(abs(loaded.velocity.x-1)<0.001 && abs(loaded.omega.y-0.5)<0.001,"doubling mass and inertia halves response to equal forces and torques")
    }
}
