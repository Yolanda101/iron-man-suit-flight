import Foundation
import simd

struct PoweredSuitNozzlePose {
    let role: FlightOutlet.Site
    let offset: Vec    // from the animated figure origin, in world axes
    let normal: Vec
    var availability: Float = 1
}

struct PoweredSuitJetCommand: Codable {
    let direction: Vec
    let force: Float  // newtons allocated to this outlet
}

/// Allocates physically delivered forces within each animated nozzle's cone.
/// Torque is measured about the suit's centre of mass.
struct PoweredSuitThrustAllocation {
    let commands: [PoweredSuitJetCommand]
    let force: Vec
    let torque: Vec
    let totalForce: Float

    static func solve(_ nozzles: [PoweredSuitNozzlePose], centre: Vec, force target: Vec,
                      torque requestedTorque: Vec, budget: Float, chest: Float, directVertical: Bool = false,
                      stabilize:Bool=false) -> Self {
        let arms = nozzles.map { $0.offset - centre }
        let momentWeight: Float = 16
        let planarWeight: Float = directVertical ? 24:1
        let forceWeights=Vec(planarWeight,1,planarWeight)
        let chestCount = max(1, nozzles.lazy.filter { $0.role == .chest }.count)
        let chestBudget = max(0, min(budget * 0.22, chest)) / Float(chestCount)
        let maxima = nozzles.map { nozzle -> Float in
            let share: Float
            switch nozzle.role {
            case .sole: share = 0.53
            case .palm: share = 0.29
            case .back: share = 0.29
            case .chest: return chestBudget * limit(nozzle.availability, 0, 1)
            }
            return budget * share * limit(nozzle.availability, 0, 1)
        }
        var forces = Array(repeating: Vec.zero,count:nozzles.count)
        let movable = nozzles.indices.filter {nozzles[$0].role != .chest && maxima[$0] > 0}
        var reserved: Float = 0
        for i in nozzles.indices where nozzles[i].role == .chest {
            forces[i] = -nozzles[i].normal * maxima[i]
            reserved += maxima[i]
        }
        // Use the same wrench residual for every outlet in a pass. Updating it
        // after each nozzle makes symmetric jets depend on mesh export order.
        let step = 0.96 / max(1,movable.reduce(Float(0)) {sum,i in
            sum + planarWeight + momentWeight * simd_length_squared(arms[i])
        })
        var trial = forces
        var next = forces
        let mobileBudget=max(0,budget-reserved)
        for pass in 0..<(directVertical ? 40:24) {
            let wrench=result(of:trial,arms:arms)
            let forceError = (target-wrench.force)*forceWeights
            let momentError = (requestedTorque-wrench.torque)*momentWeight
            var total: Float = 0
            for i in movable {
                let error = forceError + simd_cross(momentError,arms[i])
                next[i] = project(trial[i]+error*step,nozzle:nozzles[i],maximum:maxima[i])
                total += simd_length(next[i])
            }
            let scale = min(1,mobileBudget/max(0.0001,total))
            let momentum = Float(pass)/Float(pass+3)
            for i in movable {
                let accepted = next[i]*scale
                trial[i] = accepted+(accepted-forces[i])*momentum
                forces[i] = accepted
            }
        }
        // A lateral force that lies outside the available cones must not turn
        // into a large unwanted rotation. Reallocate only the residual moment,
        // keeping every outlet inside its cone and the same shared budget.
        if stabilize && !directVertical {
            let residual=requestedTorque-result(of:forces,arms:arms).torque
            if simd_length_squared(residual)>4 {
                var response=matrix_identity_float3x3*0.001
                for i in movable {
                    let r=arms[i]
                    response += matrix_identity_float3x3*simd_length_squared(r) -
                        simd_float3x3(columns:(r*r.x,r*r.y,r*r.z))
                }
                let inverse=response.inverse
                var error=residual
                for _ in 0..<6 {
                    let correction=inverse*error
                    var total:Float=0
                    for i in movable {
                        forces[i]=project(forces[i]+simd_cross(correction,arms[i]),
                                          nozzle:nozzles[i],maximum:maxima[i])
                        total += simd_length(forces[i])
                    }
                    if total>mobileBudget {
                        let ratio=mobileBudget/total
                        for i in movable {forces[i] *= ratio}
                    }
                    error=requestedTorque-result(of:forces,arms:arms).torque
                    if simd_length_squared(error)<4 {break}
                }
            }
        }
        let wrench=result(of:forces,arms:arms)
        let total = forces.reduce(Float(0)) { $0 + simd_length($1) }
        return Self(commands: zip(nozzles, forces).map { nozzle, reaction in
            PoweredSuitJetCommand(direction: unit(-reaction, fallback: nozzle.normal),
                                  force: simd_length(reaction))
        }, force: wrench.force, torque: wrench.torque, totalForce: total)
    }

    private static func result(of forces:[Vec],arms:[Vec])->(force:Vec,torque:Vec) {
        var force=Vec.zero,torque=Vec.zero
        for i in forces.indices {
            force += forces[i]
            torque += simd_cross(arms[i],forces[i])
        }
        return (force,torque)
    }

    private static func project(_ force: Vec, nozzle: PoweredSuitNozzlePose, maximum: Float) -> Vec {
        let axis = -nozzle.normal
        let axial = simd_dot(force, axis)
        let sideways = force - axis * axial
        let lateral = simd_length(sideways)
        let cone: Float = nozzle.role == .palm ? 48 : nozzle.role == .sole ? 36 : 28
        let c = cos(cone * radians), s = sin(cone * radians)
        if axial >= 0 && lateral * c <= axial * s {
            return force * min(1, maximum / max(0.0001, simd_length(force)))
        }
        let projected = axial * c + lateral * s
        guard projected > 0 else {return .zero}
        return (axis * c + unit(sideways, fallback: .zero) * s) * min(maximum, projected)
    }
}
