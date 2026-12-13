# Mark 7 Flight Lab

**钢铁侠 Mark 7 飞行体验版** · A standalone Iron Man Mark 7 flight simulator for Apple Silicon

[下载 Mac 体验版 · Download for Mac](https://github.com/Yolanda101/iron-man-suit-flight/releases/download/v1.0.0/Mark7-Flight-Lab-1.0.0-arm64.zip)　[本地导入 · Import](Docs/Mark7.md)　[飞控接口 · API](Docs/Flight.md)　[署名 · Credits](NOTICE.md)

![Mark 7 飞行实机画面 · A cruise frame from the packaged player](Docs/flight.png)

## 直接飞行

在 Apple Silicon、macOS 13 或更高版本上解压下载包，打开 `Mark 7 Flight Lab.app`。在展示台拖动鼠标查看战甲，按 `Tab` 进入飞行。先按住 `W` 加速，再用 `Q` 或 `E` 转向。按 `X` 减速，按回车自动降落。

体验版内置受保护的 Mark 7，离线运行。无需安装原游戏、Xcode 或 Blender。应用采用本机临时签名，未经过 Apple 公证。请先按 [发布页](https://github.com/Yolanda101/iron-man-suit-flight/releases/tag/v1.0.0) 的 SHA-256 校验下载包。

## Fly on Mac

On an Apple Silicon Mac running macOS 13 or later, unzip the player and open `Mark 7 Flight Lab.app`. Drag to inspect the armor. Press `Tab` to fly, hold `W` to accelerate, then try `Q` and `E` to turn. Brake with `X` and press Return to land.

The player runs offline with a protected Mark 7 runtime asset. You do not need the full game, Xcode or Blender. The app is ad-hoc signed and has not been notarized by Apple. Check the SHA-256 in the [release](https://github.com/Yolanda101/iron-man-suit-flight/releases/tag/v1.0.0) before opening the download.

| 操作 · Action | 键位 · Controls |
| --- | --- |
| 展示台和飞行切换 · Studio / flight | `Tab` |
| 加速、减速 · Accelerate / slow down | `W` / `S` |
| 左转、右转 · Turn left / right | `Q` / `E` |
| 上升、下降 · Climb / descend | `U` / `J` |
| 滚转 · Roll | `A` / `D` |
| 侧移 · Strafe | `,` / `.` |
| 制动 · Brake | `X` |
| 自动降落、取消降落、再次起飞 · Land / cancel / lift off | `Return` |
| 辅助飞行 · Toggle assistance | `0` |
| 真空短时增推 · Vacuum boost | `;` |
| 环视、缩放、视角复位 · Orbit / zoom / reset camera | 拖动 / 滚轮 / 空格 · Drag / scroll / Space |
| 重置飞行、返回展示台 · Reset flight / back to studio | `R` / `Esc` |

![Mark 7 展示台实机画面 · Studio view in the same player](Docs/mark7.png)

## 源码 · Source

本仓库从《鹰击长空》独立出模型适配、飞行控制和展示程序。飞控包含六自由度运动、推力变化、姿态辅助、能源消耗、移动平台起降和双向汇合接口。飞行时根据速度和加速度调整头、颈、手臂和双腿。默认体验版提供单人自由飞行，长机汇合需要宿主游戏传入长机状态。数值为游戏设定。

The Swift package separates flight control, model adaptation and the native viewer from the original game. It includes six-degree-of-freedom motion, thrust response, assisted controls, energy use, moving surfaces and a host interface for rendezvous. The rig responds to acceleration and speed. The player provides solo free flight. Rendezvous requires a host to supply an aircraft. All performance limits are fictional game settings.

### 运行飞控 · Run the controller

使用 Swift 5.10 或更新版本的 macOS 工具链及 Python 3.9 以上版本。下面的检查和回放不需要第三方模型或 Python 扩展包。

Use a macOS toolchain with Swift 5.10 or later and Python 3.9+. These tests and replays need no third-party models or Python packages.

```sh
git clone https://github.com/Yolanda101/iron-man-suit-flight.git
cd iron-man-suit-flight
sh Tools/check.sh
swift run -c release SuitTrace > assisted.csv
swift run -c release SuitTrace --manual > manual.csv
```

### 编辑或重新构建模型 · Edit or rebuild the model

按[导入指南](Docs/Mark7.md)在本地转换已取得许可的模型。导入完成后，可用下面的命令预览、检查骨架并输出飞行画面。仓库提供工具和适配数据，未附可提取的第三方网格、贴图或发行包密钥。

Follow the [import guide](Docs/Mark7.md) to convert your own licensed copy locally. These commands preview the result, validate the rig and capture a cruise frame. The source tree contains tools and rig metadata. Third-party meshes, texture maps and the protected player’s release assets are excluded.

```sh
python3 Tools/check_asset.py --model LocalAssets/Mark7/Mark7.glb
swift run -c release SuitLab
swift run -c release SuitLab --flight-snapshot flight.png
```

战甲原模型由 [jcp0072 / @jordi_creates](https://www.cgtrader.com/free-3d-models/character/sci-fi-character/iron-man-mark-7-921b97bf-4e87-408e-99aa-6fc82c720e0a) 创作。Original Mark 7 model by jcp0072 / @jordi_creates. [完整署名和使用范围 · Attribution and scope](NOTICE.md).
