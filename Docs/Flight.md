# SuitFlight

[中文](#中文) · [English](#english) · [Mark 7](Mark7.md)

## 中文

`FlightController` 是一个独立的值类型。每位飞行员各持有一个实例。模拟使用米、秒和弧度，世界坐标为 X 向右、Y 向上、Z 向前，位置原点在战甲脚底。`charge` 的范围为 0 至 1。`speed` 是相对空气的速度，地面系速度向量为 `velocity`。在真空中 `mach` 为空。

```swift
import SuitFlight

var pilot = FlightController(position: SIMD3(0, 120, 0))
for _ in 0..<180 {
    pilot.step(PilotInput(forward: 1, lift: 0.2), dt: 1.0 / 60)
}
let sample = pilot.state
print(sample.position, sample.speed, sample.charge)
```

- 每个控制轴接收 −1 至 1。建议使用 60 Hz 固定步长。单次调用接受大于零且不超过一秒的 `dt`，内部会细分。暂停时不必推进。
- `orientation` 表示物理朝向，`visualOrientation` 叠加躯干前倾和侧倾。`flightBlend`、`braking`、`climbing` 和带符号的 `sideLoad` 用于关节动画。`Sources/SuitLab/SuitRig.swift` 示范了如何把这些量映射到骨架。
- `step` 的 `surface` 表示当前支撑平面，传本帧结束时的高度和平台世界速度。`terrain` 只供前方高度采样，宿主仍需提供实际接触面和障碍物。着陆后调用 `takeOff()` 可再次起飞。撞击后新建实例。
- `outlets` 为空时使用合并推力模型，独立体验版默认采用此方式。接入逐喷口解算时，传当前骨骼挂点相对脚底的偏移和排气方向，二者均用世界坐标。`jets` 按输入顺序返回各喷口方向和牛顿数。`availability` 为零的挂点不出力。
- 调用 `recall(_:)` 后，每帧传入更新后的 `LeadSnapshot`。宿主根据 `leadGuidance` 自行移动长机。主动操纵、制动、着陆或长机数据中断均会取消汇合。只有宿主允许登舱、位置误差小于 0.8 米、相对速度小于 2.4 米每秒且已进入伴飞阶段时，`readyToBoard` 才会为真。宿主负责接下来的登舱动画。

## English

Use one `FlightController` value per pilot. The world uses meters, seconds and radians, with +X right, +Y up and +Z forward. Position is measured at the feet. `charge` is a fraction. `speed` is airspeed, `velocity` is world velocity, and `mach` is absent in vacuum. The example above advances three seconds of diagonal ascent.

- Axes accept −1 through 1. Use a fixed 60 Hz tick. Each call accepts a positive `dt` of at most one second and subdivides internally. Skip the call while paused.
- `orientation` is the physical attitude. `visualOrientation` adds body lean. The rig uses `flightBlend`, `braking`, `climbing` and signed `sideLoad`. See [SuitRig.swift](../Sources/SuitLab/SuitRig.swift).
- `surface` defines a support plane with its end-of-tick height and world velocity. `terrain` provides look-ahead samples only. The host owns contact surfaces and obstacles. Call `takeOff()` after landing. Create a new controller after impact.
- Empty `outlets` select aggregate propulsion, used by the player. For per-outlet allocation, supply offsets from the feet and exhaust directions in world axes for the current pose. `jets` returns directions and forces in newtons in input order. Set `availability` to zero to disable a socket.
- Call `recall(_:)` once, then supply a fresh `LeadSnapshot` on every tick. Move the host aircraft using `leadGuidance`. Steering, braking, landing or a missing snapshot cancels rendezvous. `readyToBoard` requires formation, host clearance, a distance below 0.8 m and relative speed below 2.4 m/s. The host handles the boarding animation.

## 验证 · Verification

`sh Tools/check.sh` 编译飞控并运行回归检查，同时核对骨架文件。使用完整 Xcode 时也可运行 `swift test`。`SuitTrace` 以 60 Hz 回放输入，每秒输出 10 行 CSV，接地帧单独保留。

`sh Tools/check.sh` builds the flight regressions and checks skeleton integrity without XCTest. A full Xcode installation can also use `swift test`. `SuitTrace` replays at 60 Hz, emits CSV at 10 Hz and keeps the touchdown frame.

| 游戏参数 · Simulator settings | 数值 · Value |
| --- | --- |
| 大气速度上限 · Atmospheric cap | Mach 11 |
| 大气纵向加速度上限 · Atmospheric longitudinal limit | 5.2 g |
| 初始推力变化率上限 · Initial thrust slew limit | 15.2 g/s |
| 真空持续推力、短时增推 · Sustained / boosted vacuum acceleration | 2 g / 4 g |
| 增推储备、恢复 · Boost reserve / recharge | 8 s / 12 s |
| 真空速度上限 · Vacuum speed cap | 9.2 km/s |
| 上升推力截止高度 · Powered ascent cutoff | 400 km |

这些数值用于游戏，实际轨迹取决于当前状态，惯性可使高度超过上升推力截止点。The limits describe game behavior. The trajectory depends on initial conditions and inertia can carry the suit above the powered cutoff.
