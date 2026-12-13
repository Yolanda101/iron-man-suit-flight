import Foundation
import simd

typealias Vec = SIMD3<Float>
typealias V4 = SIMD4<Float>
let radians = Float.pi / 180
let worldUp = Vec(0, 1, 0)

func limit(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(hi, max(lo, v)) }
func approach(_ value: Float, _ goal: Float, _ amount: Float) -> Float {
    value + limit(goal - value, -amount, amount)
}
func angleDelta(_ a: Float, _ b: Float) -> Float { atan2(sin(b - a), cos(b - a)) }
func wrapAngle(_ a: Float) -> Float { atan2(sin(a), cos(a)) }
func unit(_ v: Vec, fallback: Vec = Vec(0,0,1)) -> Vec {
    let n = simd_length(v)
    return n > 0.00001 ? v / n : fallback
}
func direction(_ yaw: Float, _ pitch: Float) -> Vec {
    Vec(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
}
struct Basis: Codable {
    var right: Vec
    var up: Vec
    var forward: Vec
    init(right: Vec, up: Vec, forward: Vec) { self.right=right; self.up=up; self.forward=forward }
    init(yaw: Float, pitch: Float, bank: Float) {
        forward = direction(yaw, pitch)
        let horizontal = Vec(cos(yaw),0,-sin(yaw))
        let vertical = simd_cross(forward, horizontal)
        right = horizontal * cos(bank) - vertical * sin(bank)
        up = vertical * cos(bank) + horizontal * sin(bank)
    }
    func transform(_ v: Vec) -> Vec { right*v.x + up*v.y + forward*v.z }
}


func fade(_ low: Float,_ high: Float,_ x: Float) -> Float {
    let t=limit((x-low)/(high-low),0,1)
    return t*t*(3-2*t)
}

extension Basis {
    func blended(to next:Basis,fraction:Float)->Basis {
        let from=simd_quatf(simd_float3x3(columns:(right,up,forward)))
        let to=simd_quatf(simd_float3x3(columns:(next.right,next.up,next.forward)))
        let columns=simd_float3x3(simd_slerp(from,to,fraction)).columns
        return Basis(right:columns.0,up:columns.1,forward:columns.2)
    }
}
