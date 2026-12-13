import AppKit
import SceneKit

struct LabError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Skinned mesh reader for this project's self-contained glTF 2.0 exports.
/// Mesh coordinates are already in metres, upright along +Y, facing +Z.
enum SuitModel {
    private struct Header: Decodable {
        struct View: Decodable {
            let byteOffset: Int?
            let byteLength: Int
            let byteStride: Int?
            let buffer: Int
        }
        struct Accessor: Decodable {
            let bufferView: Int
            let byteOffset: Int?
            let count: Int
            let componentType: Int
            let type: String
        }
        struct Mesh: Decodable {
            struct Primitive: Decodable {
                let attributes: [String: Int]
                let indices, material: Int
                let mode: Int?
            }
            let primitives: [Primitive]
        }
        struct Texture: Decodable { let source: Int }
        struct Image: Decodable { let bufferView: Int }
        struct Material: Decodable {
            struct Map: Decodable { let index: Int }
            struct PBR: Decodable {
                let baseColorTexture, metallicRoughnessTexture: Map?
                let baseColorFactor: [CGFloat]?
                let metallicFactor, roughnessFactor: CGFloat?
            }
            let name: String?
            let emissiveFactor: [CGFloat]?
            let emissiveTexture, normalTexture: Map?
            let pbrMetallicRoughness: PBR
        }
        let bufferViews: [View]
        let accessors: [Accessor]
        let meshes: [Mesh]
        let nodes: [SuitJoint]
        let skins: [SuitSkin]
        let textures: [Texture]
        let images: [Image]
        let materials: [Material]
    }

    static func load(_ url: URL?) throws -> SuitRig {
        let invalid = LabError("Unsupported GLB. Use the Mark 7 export made by Tools/mark7/convert.py.")
        let bytes = try SuitAsset.data(from: url)
        let size = bytes.count
        guard (28...268_435_456).contains(size) else { throw invalid }
        func word(_ index: Int) -> Int {
            bytes.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: index, as: UInt32.self)) }
        }
        guard word(0) == 0x46546C67, word(4) == 2, word(8) == size,
              word(16) == 0x4E4F534A, word(12) <= size - 28 else { throw invalid }
        let jsonEnd = 20 + word(12), start = jsonEnd + 8
        guard word(jsonEnd+4) == 0x004E4942, word(jsonEnd) == size-start else { throw invalid }
        let doc = try JSONDecoder().decode(Header.self, from: bytes[20..<jsonEnd])
        func view(_ id: Int) throws -> Data {
            guard doc.bufferViews.indices.contains(id) else { throw invalid }
            let v = doc.bufferViews[id], offset = v.byteOffset ?? 0
            guard v.buffer == 0, v.byteStride == nil, offset >= 0, offset <= size-start,
                  v.byteLength > 0, v.byteLength <= size-start-offset else { throw invalid }
            return bytes.subdata(in: start+offset..<start+offset+v.byteLength)
        }
        func attribute(_ id: Int?, _ type: String, _ width: Int, _ component: Int = 5126) throws -> Data {
            guard let id, doc.accessors.indices.contains(id) else { throw invalid }
            let a = doc.accessors[id], offset = a.byteOffset ?? 0
            let chunk = try view(a.bufferView)
            guard a.componentType == component, a.type == type,
                  offset >= 0, offset <= chunk.count, a.count > 0,
                  a.count <= (chunk.count-offset)/width else { throw invalid }
            return chunk.subdata(in: offset..<offset+a.count*width)
        }

        var cached = [Int: NSImage]()
        func texture(_ ref: Header.Material.Map) throws -> NSImage {
            guard doc.textures.indices.contains(ref.index) else { throw invalid }
            let id = doc.textures[ref.index].source
            if let image = cached[id] { return image }
            guard doc.images.indices.contains(id),
                  let image = NSImage(data: try view(doc.images[id].bufferView)) else { throw invalid }
            cached[id] = image
            return image
        }
        func rgb(_ c: [CGFloat], scale: CGFloat = 1) throws -> NSColor {
            guard c.count >= 3 else { throw invalid }
            guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
                  let linear = NSColorSpace(cgColorSpace: space) else { throw invalid }
            return NSColor(colorSpace: linear, components: [c[0]*scale, c[1]*scale, c[2]*scale, 1], count: 4)
        }
        let materials = try doc.materials.map { source -> SCNMaterial in
            let material = SCNMaterial(), pbr = source.pbrMetallicRoughness
            material.name = source.name
            material.lightingModel = .physicallyBased
            material.isDoubleSided = true
            if let ref = pbr.baseColorTexture {
                material.diffuse.contents = try texture(ref)
            } else {
                material.diffuse.contents = try rgb(pbr.baseColorFactor ?? [1, 1, 1])
            }
            if let ref = pbr.metallicRoughnessTexture {
                let image = try texture(ref)
                material.metalness.contents = image
                material.metalness.textureComponents = .blue
                material.roughness.contents = image
                material.roughness.textureComponents = .green
            } else {
                material.metalness.contents = pbr.metallicFactor ?? 1
                material.roughness.contents = pbr.roughnessFactor ?? 1
            }
            if pbr.baseColorTexture != nil, let factor = pbr.baseColorFactor, factor != [1, 1, 1, 1] {
                material.multiply.contents = try rgb(factor)
            }
            if let ref = source.normalTexture {
                material.normal.contents = try texture(ref)
            }
            if let ref = source.emissiveTexture {
                material.emission.contents = try texture(ref)
            } else if let c = source.emissiveFactor {
                material.emission.contents = try rgb(c, scale: 2.6)
            }
            return material
        }

        // Batch the individual plates by material before handing them to SceneKit.
        guard doc.skins.count == 1, let skin = doc.skins.first,
              (1...256).contains(skin.joints.count) else { throw invalid }
        var joints = Data(), weights = Data()
        var points = Data(), normals = Data(), uv = Data()
        var triangles = Array(repeating: [UInt32](), count: materials.count)
        var totalIndices = 0
        for mesh in doc.meshes {
            for part in mesh.primitives {
                guard (part.mode ?? 4) == 4, materials.indices.contains(part.material),
                      doc.accessors.indices.contains(part.indices) else { throw invalid }
                let base = UInt32(points.count / 12)
                let p = try attribute(part.attributes["POSITION"], "VEC3", 12)
                let n = try attribute(part.attributes["NORMAL"], "VEC3", 12)
                let t = try attribute(part.attributes["TEXCOORD_0"], "VEC2", 8)
                let count = p.count / 12
                guard n.count == p.count, t.count == count*8, Int(base)+count <= 4_000_000 else { throw invalid }
                guard let id = part.attributes["JOINTS_0"], doc.accessors.indices.contains(id) else { throw invalid }
                let format = doc.accessors[id].componentType
                guard format == 5121 || format == 5123 else { throw invalid }
                let widthPerJoint = format == 5121 ? 1 : 2
                let j = try attribute(id, "VEC4", 4*widthPerJoint, format)
                let w = try attribute(part.attributes["WEIGHTS_0"], "VEC4", 16)
                guard j.count == count*4*widthPerJoint, w.count == count*16 else { throw invalid }
                if format == 5121 {
                    j.map(UInt16.init).withUnsafeBytes { joints.append(contentsOf: $0) }
                } else {
                    joints.append(j)
                }
                weights.append(w)
                points.append(p)
                normals.append(n)
                uv.append(t)
                let index = doc.accessors[part.indices]
                guard (index.componentType == 5123 || index.componentType == 5125),
                      index.count > 0, index.count % 3 == 0, index.count <= 12_000_000-totalIndices else { throw invalid }
                totalIndices += index.count
                let width = index.componentType == 5123 ? 2 : 4
                let raw = try attribute(part.indices, "SCALAR", width, index.componentType)
                try raw.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                    for pos in stride(from: 0, to: buffer.count, by: width) {
                        let value = width == 2 ? UInt32(buffer.loadUnaligned(fromByteOffset: pos, as: UInt16.self))
                            : buffer.loadUnaligned(fromByteOffset: pos, as: UInt32.self)
                        guard value < count else { throw invalid }
                        triangles[part.material].append(base + value)
                    }
                }
            }
        }
        guard !points.isEmpty else { throw invalid }
        func source(_ data: Data, _ semantic: SCNGeometrySource.Semantic, _ channels: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: data, semantic: semantic, vectorCount: points.count / 12,
                              usesFloatComponents: true, componentsPerVector: channels,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: channels*4)
        }
        let used = triangles.indices.filter { !triangles[$0].isEmpty }
        let geometry = SCNGeometry(sources: [source(points, .vertex, 3), source(normals, .normal, 3),
                                             source(uv, .texcoord, 2)],
                                   elements: used.map { SCNGeometryElement(indices: triangles[$0], primitiveType: .triangles) })
        geometry.materials = used.map { materials[$0] }
        guard joints.withUnsafeBytes({ $0.bindMemory(to: UInt16.self).allSatisfy { $0 < skin.joints.count } }),
              weights.withUnsafeBytes({ raw in
                  for offset in stride(from: 0, to: raw.count, by: 16) {
                      let w = raw.loadUnaligned(fromByteOffset: offset, as: SIMD4<Float>.self)
                      guard simd_reduce_min(w) >= 0, abs(simd_reduce_add(w) - 1) < 0.001 else { return false }
                  }
                  return true
              })
        else { throw invalid }
        let indices = SCNGeometrySource(data: joints, semantic: .boneIndices, vectorCount: points.count / 12,
                                        usesFloatComponents: false, componentsPerVector: 4,
                                        bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
        return try SuitRig(geometry: geometry, joints: skin.joints, nodes: doc.nodes,
                           inverseBinds: attribute(skin.inverseBindMatrices, "MAT4", 64),
                           weights: source(weights, .boneWeights, 4), indices: indices)
    }
}
