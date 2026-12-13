import Foundation

/// Flight and servo demand use energy units. The public gauge reports a fill fraction.
struct PoweredSuitReactor: Codable {
    static let capacity:Double=3
    private static let secondsPerUnit:Double=900
    static let ratedEndurance=capacity*secondsPerUnit
    private var stored: Double
    private(set) var continuousLoad: Float = 0

    init(charge: Float = 1) {
        stored=charge.isFinite ? Double(limit(charge,0,1))*Self.capacity:0
    }

    var charge: Float { Float(stored/Self.capacity) }
    var isPowered: Bool { stored > 0 }


    @discardableResult
    mutating func recharge(upTo amount: Float) -> Float {
        guard amount.isFinite, amount>0 else {return 0}
        let before=stored
        stored=min(Self.capacity,stored+Double(amount)*Self.capacity)
        return Float((stored-before)/Self.capacity)
    }

    /// Returns the time actually funded this frame. The caller integrates any
    /// remaining time with unpowered dynamics, including a mid-frame cutoff.
    mutating func supply(_ dt: Float, propulsiveG: Float = 0, attitudeG: Float = 0,
                         boosting: Bool = false, groundDuty: Float = 0, headDuty: Float = 0,
                         radarOn: Bool) -> Float {
        guard dt.isFinite, dt > 0, isPowered else { return 0 }
        let main = 0.78 * limit(propulsiveG / PoweredSuitFlight.peakPropulsiveG, 0, 1)
        let attitude = 0.18 * limit(attitudeG / 2, 0, 1)
        let servos = 0.28 * limit(groundDuty, 0, 1) + 0.025 * limit(headDuty, 0, 1)
        continuousLoad = min(1, 0.035 + main + attitude + servos
                             + (radarOn ? 0.055 : 0) + (boosting ? 0.045 : 0))
        let rate = Double(continuousLoad) / Self.secondsPerUnit
        let poweredTime = min(Double(dt), stored / rate)
        let frameCost = Double(dt) * rate
        stored = max(0, stored - frameCost)
        return Float(poweredTime)
    }

    mutating func spend(_ amount: Float) -> Bool {
        guard amount.isFinite, amount > 0, stored >= Double(amount) else { return false }
        stored -= Double(amount)
        return true
    }

}
