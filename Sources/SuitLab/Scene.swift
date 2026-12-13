import AppKit
import SceneKit
import SuitFlight

/// The camera and suit stay near the origin at high world altitudes.
final class LabScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let rig: SuitRig
    let pivot = SCNNode()
    let stage = SCNNode()
    let ground = SCNNode()
    var orbit: Float = 0.48
    var elevation: Float = 0.10
    var range: Float = 3.72
    private(set) var flying = false

    private let studio = Sky.gradient([0x060a0f, 0x142536, 0x304755, 0x141f2b, 0x080d14])
    private let sky = Sky.gradient([0x0f334a, 0x728895, 0xffd6aa, 0xb6d2dc, 0x669abf, 0x264267])

    init(modelURL: URL?) throws {
        let root = scene.rootNode
        rig = try SuitModel.load(modelURL)
        let suit = rig.root
        pivot.addChildNode(suit)
        suit.simdPosition.y = -0.88
        root.addChildNode(pivot)
        root.addChildNode(stage)
        root.addChildNode(ground)
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 33
        camera.camera?.zNear = 0.035
        camera.camera?.zFar = 12_000
        camera.camera?.wantsHDR = true
        camera.camera?.wantsExposureAdaptation = false
        camera.camera?.bloomIntensity = 0.32
        camera.camera?.bloomThreshold = 0.95
        camera.camera?.bloomBlurRadius = 9
        camera.camera?.vignettingIntensity = 0.35
        root.addChildNode(camera)
        scene.lightingEnvironment.contents = Sky.studioPanels()
        scene.lightingEnvironment.intensity = 0.94
        light(at: [-3, 4, 4], color: 0xffefd9, intensity: 1_300)
        light(at: [2, 2, -3], color: 0x8cdfff, intensity: 1_850)
        light(at: [-4, 1, -2], color: 0xffb873, intensity: 850)
        light(at: [3, 0.6, 3], color: 0xb9d3ff, intensity: 460)

        // The floor texture is tiled in world space. Translate just one period to
        // avoid jitter after travelling many kilometres away from the spawn point.
        let floor = SCNPlane(width: 24_576, height: 24_576)
        let map = SCNMaterial()
        map.lightingModel = .constant
        map.diffuse.contents = Sky.grid()
        map.diffuse.wrapS = .repeat
        map.diffuse.wrapT = .repeat
        map.diffuse.mipFilter = .linear
        map.diffuse.maxAnisotropy = 8
        map.diffuse.contentsTransform = SCNMatrix4MakeScale(48, 48, 1)
        floor.materials = [map]
        ground.geometry = floor
        ground.eulerAngles.x = -.pi/2
        buildStage()
        display(false)
    }

    func display(_ flight: Bool) {
        flying = flight
        rig.activate(flight)
        stage.isHidden = flight
        ground.isHidden = !flight
        scene.background.contents = flight ? sky : studio
        scene.fogColor = Sky.color(0xf6d5b1)
        scene.fogStartDistance = flight ? 320 : 0
        scene.fogEndDistance = flight ? 1_550 : 0
        resetView()
    }

    func resetView() {
        orbit = flying ? .pi : 0.48
        elevation = flying ? 0.33 : 0.10
        range = flying ? 6 : 3.72
    }

    func update(_ state: FlightState) {
        if flying { rig.pose(state) }
        let forward = state.orientation.act(SIMD3<Float>(0, 0, 1))
        // SceneKit has -X on screen right when the camera looks along +Z.
        // Reflect the flight frame about X so Q/E agree with the chase view.
        let heading = atan2(-forward.x, forward.z)
        let q = state.visualOrientation.vector
        pivot.simdOrientation = flying ? simd_quatf(ix: q.x, iy: -q.y, iz: -q.z, r: q.w) : simd_quatf(angle: 0, axis: [0,1,0])
        let p = state.position
        ground.simdPosition = [p.x.truncatingRemainder(dividingBy: 512), -p.y-0.88,
                               -p.z.truncatingRemainder(dividingBy: 512)]
        let theta = orbit + (flying ? heading : 0)
        camera.simdPosition = range * SIMD3<Float>(cos(elevation)*sin(theta), sin(elevation), cos(elevation)*cos(theta))
        // Absolute orbit avoids carrying roll from one mouse movement to the next.
        camera.simdOrientation = simd_quatf(angle: theta, axis: [0, 1, 0]) *
                                 simd_quatf(angle: -elevation, axis: [1, 0, 0])
    }

    private func light(at position: SIMD3<Float>, color: Int, intensity: CGFloat) {
        let node = SCNNode()
        node.light = SCNLight()
        node.light?.type = .directional
        node.light?.color = Sky.color(color)
        node.light?.intensity = intensity
        node.simdPosition = position
        node.simdLook(at: .zero)
        scene.rootNode.addChildNode(node)
    }

    private func buildStage() {
        let plate = SCNCylinder(radius: 1.36, height: 0.105)
        plate.radialSegmentCount = 128
        let metal = SCNMaterial()
        metal.lightingModel = .physicallyBased
        metal.diffuse.contents = Sky.color(0x28313a)
        metal.metalness.contents = 0.72
        metal.roughness.contents = 0.45
        plate.materials = [metal]
        let platform = SCNNode(geometry: plate)
        stage.addChildNode(platform)
        platform.simdPosition.y = -0.94
        let disc = SCNPlane(width: 2.72, height: 2.72)
        let overlay = SCNMaterial()
        overlay.lightingModel = .constant
        overlay.diffuse.contents = Sky.disc()
        overlay.diffuse.maxAnisotropy = 8
        overlay.diffuse.mipFilter = .linear
        disc.materials = [overlay]
        let plane = SCNNode(geometry: disc)
        plane.eulerAngles.x = -.pi/2
        plane.simdPosition.y = -0.886
        stage.addChildNode(plane)
    }
}

private enum Sky {
    static func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16 & 255)/255, green: CGFloat(rgb >> 8 & 255)/255,
                blue: CGFloat(rgb & 255)/255, alpha: 1)
    }

    static func gradient(_ values: [Int]) -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 768), flipped: false) { rect in
            NSGradient(colors: values.map(color))?.draw(in: rect, angle: 90)
            return true
        }
    }

    static func studioPanels() -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 512), flipped: false) { rect in
            gradient([0x30363c, 0x1d2531, 0x777f8e, 0xb4c3d1]).draw(in: rect)
            for (x, width, tone) in [(70,60,0xfff7e8), (260,120,0xffefe3), (548,35,0xd1f5ff),
                                     (715,100,0xf1faff), (920,16,0xe8fbff)] {
                color(tone).setFill()
                NSRect(x: x, y: 182, width: width, height: 198).fill()
            }
            return true
        }
    }

    static func disc() -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
            NSGradient(colors: [color(0x020509), color(0x17202a), color(0x303944), color(0x141c23)])?
                .draw(in: NSBezierPath(ovalIn: rect), relativeCenterPosition: .zero)
            let shadow = NSGradient(colors: [NSColor.black.withAlphaComponent(0.92), NSColor.clear])
            for x in [380, 528] {
                shadow?.draw(in: NSBezierPath(ovalIn: NSRect(x: x, y: 418, width: 116, height: 190)),
                             relativeCenterPosition: .zero)
            }
            for inset in [10, 23, 57, 247] {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: CGFloat(inset), dy: CGFloat(inset)))
                ring.lineWidth = inset == 23 ? 4.5 : 1.6
                color(inset == 23 ? 0x8de7fa : 0x527482).setStroke()
                ring.stroke()
            }
            return true
        }
    }

    static func grid() -> NSImage {
        NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
            color(0x204456).setFill()
            rect.fill()
            for i in 0..<32 {
                let major = i % 4 == 0
                color(major ? 0x487489 : 0x2e5566).setFill()
                let thickness = major ? 2 : 1
                NSRect(x: 32*i, y: 0, width: thickness, height: 1024).fill()
                NSRect(x: 0, y: 32*i, width: 1024, height: thickness).fill()
            }
            color(0xcfa86c).setFill()
            for i in 0..<8 {
                NSRect(x: 510, y: 128*i+26, width: 4, height: 45).fill()
            }
            return true
        }
    }
}
