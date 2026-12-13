import Foundation
import SuitFlight

// One repeatable flight. CSV goes to stdout, diagnostics to stderr.
let args = Array(CommandLine.arguments.dropFirst())
if args == ["--help"] || args == ["-h"] {
    print("swift run SuitTrace [--manual]   # a 60 Hz control replay sampled at 10 Hz")
    exit(0)
}
guard args.isEmpty || args == ["--manual"] else {
    FileHandle.standardError.write(Data("Expected --manual, --help or no arguments\n".utf8))
    exit(2)
}
let assisted = args.isEmpty
let stages: [(String, Int, PilotInput)] = [
    ("hover", 60, .init()),
    ("W", 240, .init(forward: 1)),
    ("Q", 60, .init(turn: -1)),
    ("settle", 120, .init()),
    ("E", 60, .init(turn: 1)),
    ("X", 60, .init(brake: true)),
    ("brake_release", 420, .init()),
    ("U", 30, .init(lift: 1)),
    ("hold_up", 210, .init()),
    ("J", 30, .init(lift: -1)),
    ("hold_down", 210, .init()),
    ("land", 2700, .init(landing: true))
]

var controller = FlightController()
var step = 0
print("time_s,input,mode,x_m,y_m,z_m,speed_mps,vertical_mps,yaw_deg,charge_fraction")
for (name, ticks, controls) in stages {
    var input = controls
    input.assisted = assisted
    for _ in 0..<ticks {
        let state = controller.step(input, dt: 1.0 / 60)
        step += 1
        let finished = state.mode == .landed || state.mode == .impact
        if step % 6 == 0 || finished {
            let fwd = state.orientation.act(SIMD3<Float>(0, 0, 1))
            let angle = atan2(fwd.x, fwd.z) * 180 / Float.pi
            let p = state.position
            let values = [p.x, p.y, p.z, state.speed, state.velocity.y, angle, state.charge]
                .map { String($0) }.joined(separator: ",")
            print("\(Double(step) / 60),\(name),\(state.mode.rawValue),\(values)")
        }
        if finished { exit(state.mode == .landed ? 0 : 1) }
    }
}
FileHandle.standardError.write(Data("Touchdown timed out\n".utf8))
exit(1)
