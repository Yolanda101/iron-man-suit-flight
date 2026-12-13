import AppKit
import SceneKit
import SuitFlight

private struct Options {
    var model: URL?
    var output: URL?
    var cruise = false
    static let help = """
    Mark 7 Flight Lab
    Usage: swift run SuitLab [--model path/to/suit.glb] [--snapshot image.png | --flight-snapshot image.png]
    Use your converted LocalAssets/Mark7/Mark7.glb when running the source build.
    Drag to orbit, scroll to zoom, Space to reset the view. Tab toggles studio / flight.
    W/S speed, Q/E heading, A/D roll, U/J lift, comma/period strafe, X brake.
    Return toggles landing, 0 toggles assistance, ; boosts in vacuum. R resets the flight.
    """
    init() throws {
        var args = CommandLine.arguments.dropFirst().makeIterator()
        while let flag = args.next() {
            switch (flag, args.next()) {
            case ("--model", let path?): model = URL(fileURLWithPath: path)
            case ("--snapshot", let path?), ("--flight-snapshot", let path?):
                guard output == nil else { throw LabError(Self.help) }
                output = URL(fileURLWithPath: path)
                cruise = flag == "--flight-snapshot"
            default: throw LabError(Self.help)
            }
        }
    }
}

private func snapshot(_ lab: LabScene, cruise: Bool, to destination: URL) throws {
    guard let device = MTLCreateSystemDefaultDevice() else { throw LabError("A Metal device is required.") }
    let renderer = SCNRenderer(device: device, options: nil)
    renderer.scene = lab.scene
    renderer.pointOfView = lab.camera
    var controller = FlightController()
    if cruise {
        lab.display(true)
        lab.orbit = -0.76
        lab.elevation = -0.44
        lab.range = 2.52
        for _ in 0..<180 { controller.step(PilotInput(forward: 1), dt: 1.0/60) }
    }
    lab.update(controller.state)
    let image = renderer.snapshot(atTime: 0, with: NSSize(width: 1600, height: 1000),
                                  antialiasingMode: .multisampling4X)
    guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let png = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) else {
        throw LabError("Unable to encode the scene.")
    }
    try png.write(to: destination, options: .withoutOverwriting)
    print("Wrote \(destination.lastPathComponent)")
}

private final class PilotView: SCNView, NSWindowDelegate {
    private let lab: LabScene
    private var controller = FlightController()
    private var held = Set<UInt16>()
    private var assisted = true
    private var landing = false
    private let telemetry = NSTextField(labelWithString: "")
    private let controls = NSTextField(labelWithString: "")
    private var lastTick = 0.0
    private var accumulator = 0.0
    private var timer: Timer?
    private let steering: Set<UInt16> = [13, 1, 12, 14, 0, 2, 32, 38, 43, 47, 7, 41]

    init(_ lab: LabScene) {
        self.lab = lab
        super.init(frame: NSRect(x: 0, y: 0, width: 1180, height: 760), options: nil)
        scene = lab.scene
        pointOfView = lab.camera
        antialiasingMode = .multisampling4X
        preferredFramesPerSecond = 60
        for label in [telemetry, controls] {
            label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            label.textColor = .white
            label.isSelectable = false
            label.alignment = .center
            label.drawsBackground = true
            label.backgroundColor = NSColor(white: 0.02, alpha: 0.56)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -28)
            ])
        }
        telemetry.topAnchor.constraint(equalTo: topAnchor, constant: 16).isActive = true
        controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16).isActive = true
        setFlight(false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(_:)") }
    override var acceptsFirstResponder: Bool { true }

    private func setFlight(_ active: Bool) {
        held.removeAll()
        accumulator = 0
        lastTick = CACurrentMediaTime()
        lab.display(active)
        controls.stringValue = active
            ? "  W/S speed · Q/E turn · U/J lift · A/D roll · X brake · ↩ land · 0 assist · R reset · Tab studio  "
            : "  Drag orbit · Scroll zoom · Space reset view · Tab fly  "
        redraw()
    }

    private func redraw() {
        let s = controller.state
        lab.update(s)
        if lab.flying {
            let mode = s.mode.rawValue.uppercased() + (assisted ? "  AUTO" : "  MANUAL")
            telemetry.stringValue = String(format: "  %@   %5.0f km/h   %6.0f m   %+6.1f m/s   %4.1f%%  ",
                                           mode, s.speed*3.6, s.position.y, s.velocity.y, s.charge*100)
        } else {
            telemetry.stringValue = "  MARK 7    /    STUDIO  "
        }
        needsDisplay = true
    }

    private func step() {
        guard lab.flying else { return }
        let now = CACurrentMediaTime()
        accumulator += max(0, min(0.1, now-lastTick))
        lastTick = now
        func axis(_ positive: UInt16, _ negative: UInt16) -> Float {
            (held.contains(positive) ? 1 : 0) - (held.contains(negative) ? 1 : 0)
        }
        var input = PilotInput()
        input.forward = axis(13, 1)
        input.lift = axis(32, 38)
        input.turn = axis(14, 12)
        input.roll = axis(2, 0)
        input.strafe = axis(47, 43)
        input.boost = held.contains(41)
        input.brake = held.contains(7)
        input.landing = landing
        input.assisted = assisted
        let dt = 1.0/60
        while accumulator >= dt {
            controller.step(input, dt: Float(dt))
            accumulator -= dt
        }
        redraw()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let tick = Timer(timeInterval: 1.0/60, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }
    func windowDidResignKey(_ notification: Notification) {
        held.removeAll()
        timer?.invalidate()
        timer = nil
    }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    override func keyDown(with event: NSEvent) {
        guard !event.isARepeat else { return }
        switch event.keyCode {
        case 48: setFlight(!lab.flying)
        case 49: lab.resetView()
        case 15:
            controller = FlightController()
            landing = false
            setFlight(lab.flying)
        case 29: assisted.toggle()
        case 36, 76:
            if !lab.flying { setFlight(true) }
            if controller.state.mode == .landed {
                landing = false
                controller.takeOff()
            } else {
                landing.toggle()
            }
        case 53: setFlight(false)
        case let key where steering.contains(key):
            if !lab.flying { setFlight(true) }
            landing = false
            held.insert(key)
        default: return
        }
        redraw()
    }
    override func keyUp(with event: NSEvent) { held.remove(event.keyCode) }
    override func mouseDragged(with event: NSEvent) {
        lab.orbit -= Float(event.deltaX) * 0.009
        lab.elevation = min(1.47, max(-0.45, lab.elevation + Float(event.deltaY)*0.007))
        redraw()
    }
    override func scrollWheel(with event: NSEvent) {
        lab.range = min(14, max(1.8, lab.range * exp(-Float(event.scrollingDeltaY)*0.015)))
        redraw()
    }
}

private func run() throws {
    if CommandLine.arguments.contains("--help") { print(Options.help); return }
    let options = try Options()
    let app = NSApplication.shared
    app.setActivationPolicy(options.output == nil ? .regular : .accessory)
    let lab = try LabScene(modelURL: options.model)
    if let path = options.output { try snapshot(lab, cruise: options.cruise, to: path); return }

    let view = PilotView(lab)
    let window = NSWindow(contentRect: view.bounds, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    window.title = "Mark 7 Flight Lab"
    window.minSize = NSSize(width: 800, height: 530)
    window.delegate = view
    window.contentView = view
    let menu = NSMenu()
    let applicationItem = NSMenuItem()
    let commands = NSMenu()
    commands.addItem(withTitle: "Quit Mark 7 Flight Lab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    applicationItem.submenu = commands
    menu.addItem(applicationItem)
    app.mainMenu = menu
    window.center()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(view)
    app.activate(ignoringOtherApps: true)
    withExtendedLifetime(window) { app.run() }
}

do { try run() }
catch { FileHandle.standardError.write(Data("SuitLab: \(error.localizedDescription)\n".utf8)); exit(1) }
