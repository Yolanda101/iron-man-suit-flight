import Foundation
import simd

/// SI units. Body axes are +X right, +Y up, +Z forward; rotations follow
/// the right-hand rule. Position is advanced once by the owning simulation loop.
struct RigidBody6DOF: Codable {
    var orientation:simd_quatf
    var velocity:Vec
    var omega:Vec
    var displacement=Vec.zero
    var axes:Basis {
        let r=simd_float3x3(orientation)
        return Basis(right:r.columns.0,up:r.columns.1,forward:r.columns.2)
    }
    init(axes:Basis,velocity:Vec,omega:Vec = .zero) {
        orientation=simd_normalize(simd_quatf(simd_float3x3(columns:(axes.right,axes.up,axes.forward))))
        self.velocity=velocity;self.omega=omega
    }
    struct Mass {
        let kilograms:Float,inertia:simd_float3x3,inverse:simd_float3x3
        init(kilograms:Float,inertia:simd_float3x3) {
            precondition(kilograms>0 && simd_determinant(inertia)>0)
            self.kilograms=kilograms;self.inertia=inertia;inverse=inertia.inverse
        }
    }
    struct Wrench {var force:Vec,torque:Vec} // world force N; body torque N m

    /// Midpoint integration of linear momentum and WORLD angular momentum.
    /// L = R I omega, Ldot = R M is equivalent to I*omegaDot=M-omega×I*omega.
    /// With no torque, L remains constant even for asymmetric rotating bodies.
    mutating func step(_ dt:Float,mass:Mass,wrench:(RigidBody6DOF)->Wrench) {
        guard dt>0 else {return}
        displacement = .zero
        let count=max(1,Int(ceil(dt*240))),h=dt/Float(count)
        var momentum=orientation.act(mass.inertia*omega)
        for _ in 0..<count {
            let a=wrench(self),worldMoment=orientation.act(a.torque)
            var mid=self
            mid.velocity+=a.force*(h*0.5/mass.kilograms)
            let halfMomentum=momentum+worldMoment*(h*0.5)
            mid.orientation=Self.rotated(orientation,by:omega,time:h*0.5)
            mid.omega=mass.inverse*mid.orientation.inverse.act(halfMomentum)
            let b=wrench(mid)
            displacement+=mid.velocity*h
            velocity+=b.force*(h/mass.kilograms)
            momentum+=mid.orientation.act(b.torque)*h
            orientation=Self.rotated(orientation,by:mid.omega,time:h)
            omega=mass.inverse*orientation.inverse.act(momentum)
        }
    }
    private static func rotated(_ q:simd_quatf,by omega:Vec,time:Float)->simd_quatf {
        let rate=simd_length(omega)
        guard rate>0.0000001 else {return q}
        return simd_normalize(q*simd_quatf(angle:rate*time,axis:omega/rate))
    }
}
