import Foundation
import simd

// Persist numeric components, never SIMD storage, stride or process addresses.
extension simd_quatf: Codable {
    public init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        let q = try field.decode(SIMD4<Float>.self)
        guard (0.98...1.02).contains(simd_length_squared(q)) else {
            throw DecodingError.dataCorruptedError(in:field,debugDescription:"无效姿态")
        }
        self.init(vector:q)
    }
    public func encode(to encoder: Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode(vector)
    }
}

extension simd_float3x3: Codable {
    public init(from decoder: Decoder) throws {
        var fields = try decoder.unkeyedContainer()
        let x = try fields.decode(Vec.self), y = try fields.decode(Vec.self), z = try fields.decode(Vec.self)
        guard fields.isAtEnd, simd_length_squared(x).isFinite, simd_length_squared(y).isFinite,
              simd_length_squared(z).isFinite else {
            throw DecodingError.dataCorruptedError(in:fields,debugDescription:"无效矩阵")
        }
        self.init(columns:(x,y,z))
    }
    public func encode(to encoder: Encoder) throws {
        var fields = encoder.unkeyedContainer()
        try fields.encode(columns.0)
        try fields.encode(columns.1)
        try fields.encode(columns.2)
    }
}
