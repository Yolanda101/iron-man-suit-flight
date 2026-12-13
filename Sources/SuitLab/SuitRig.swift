import SceneKit
import SuitFlight

/// The local exporter uses a single skin, mesh coordinates in metres and Y up.
struct SuitJoint: Decodable {
    let name: String?
    let children: [Int]?
}

struct SuitSkin: Decodable {
    let joints: [Int]
    let inverseBindMatrices: Int
}

final class SuitRig {
    let root = SCNNode()
    private let mesh: SCNNode
    private let skin: SCNSkinner
    private var bones = [String: SCNNode]()

    init(geometry: SCNGeometry, joints: [Int], nodes: [SuitJoint], inverseBinds: Data,
         weights: SCNGeometrySource, indices: SCNGeometrySource) throws {
        let invalid = LabError("Invalid suit joint hierarchy or bind matrices.")
        guard inverseBinds.count == joints.count * 64, Set(joints).count == joints.count,
              joints.allSatisfy(nodes.indices.contains) else { throw invalid }

        // Strip the DCC tool's per-bone rest axes. Local rotations are now in a
        // common anatomical frame, with identical bind-space pivots and weights.
        let offsets: [SIMD3<Float>] = try inverseBinds.withUnsafeBytes { raw in
            try joints.indices.map { i in
                let matrix = raw.loadUnaligned(fromByteOffset: i*64, as: simd_float4x4.self)
                let p = matrix.inverse.columns.3
                guard simd_length(p) < 10, abs(p.w-1) < 0.001 else { throw invalid }
                return [p.x, p.y, p.z]
            }
        }
        let order = Dictionary(uniqueKeysWithValues: joints.enumerated().map { ($1, $0) })
        let hierarchy = joints.map { _ in SCNNode() }
        var parents = [Int: Int]()
        for (i, node) in joints.enumerated() {
            for child in nodes[node].children ?? [] {
                guard let j = order[child] else { continue }
                guard parents.updateValue(i, forKey: j) == nil else { throw invalid }
            }
        }
        let roots = joints.indices.filter { parents[$0] == nil }
        guard roots.count == 1, let base = roots.first else { throw invalid }
        for (i, joint) in joints.enumerated() {
            var ancestor = i
            for _ in joints.indices {
                guard let parent = parents[ancestor] else { break }
                ancestor = parent
            }
            guard ancestor == base else { throw invalid }
            let bone = hierarchy[i]
            let name = (nodes[joint].name ?? "").split(separator: ":").last?.split(separator: "_").first
            bone.name = name.map(String.init)
            if let name = bone.name { bones[name] = bone }
            if let parent = parents[i] {
                bone.simdPosition = offsets[i] - offsets[parent]
                hierarchy[parent].addChildNode(bone)
            } else {
                bone.simdPosition = offsets[i]
                root.addChildNode(bone)
            }
        }
        mesh = SCNNode(geometry: geometry)
        root.addChildNode(mesh)
        let matrices = offsets.map { p in
            NSValue(scnMatrix4: SCNMatrix4MakeTranslation(-CGFloat(p.x), -CGFloat(p.y), -CGFloat(p.z)))
        }
        skin = SCNSkinner(baseGeometry: geometry, bones: hierarchy, boneInverseBindTransforms: matrices,
                          boneWeights: weights, boneIndices: indices)
        skin.skeleton = hierarchy[base]
    }

    func activate(_ flying: Bool) {
        mesh.skinner = flying ? skin : nil
    }

    /// Follow the controller's smoothed channels without adding render-rate dependent lag.
    func pose(_ state: FlightState) {
        let prone = state.flightBlend, brake = state.braking, climb = state.climbing
        // During braking and vertical flight the torso can leave the cruise
        // attitude before the propulsion blend reaches zero. Track the actual tilt.
        let chest = state.orientation.inverse.act(state.visualOrientation.act(SIMD3<Float>(0, 0, 1)))
        let extensionAmount = min(1, max(0, -chest.y))
        let bank = state.sideLoad, hover = 1 - prone
        let airborne = min(1, max(0, state.position.y / 1.5))
        func bend(_ name: String, _ pitch: Float, yaw: Float = 0, spread: Float = 0) {
            bones[name]?.simdEulerAngles = SIMD3(pitch, yaw, spread) * (.pi / 180)
        }
        bend("Spine2", -6*prone + 4*brake, spread: 3*bank)
        bend("Neck", -18*extensionAmount - 3*climb, yaw: -6*bank)
        bend("Head", -47*extensionAmount - 5*climb + 6*brake, yaw: -9*bank)
        for side: Float in [-1, 1] {
            let limb = side > 0 ? "Left" : "Right"
            let stagger = side * (4*hover + 3*brake + 3*bank)
            let open = side * (9*hover - 4*prone + 20*brake + 4*climb) + 5*bank
            bend(limb+"Arm", 12 + 6*prone - 32*brake + stagger, spread: open)
            bend(limb+"ForeArm", -6 - 11*hover - 18*brake - 4*climb)
            bend(limb+"Hand", 7*prone - 13*brake, spread: side * (9*hover + 8*brake))
            let knee = (4 + 12*hover + 21*brake + 7*climb + stagger) * airborne
            bend(limb+"UpLeg", -0.6*knee - 12*brake, spread: side * (3*hover + 5*brake) * airborne)
            bend(limb+"Leg", knee)
            bend(limb+"Foot", 29*prone + 9*climb - 0.4*knee + 4*brake)
        }
    }
}
