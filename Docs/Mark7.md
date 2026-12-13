# Mark 7 本地导入 · Local import

[中文](#中文) · [English](#english)

## 中文

直接体验可以下载 [Apple Silicon 版](https://github.com/Yolanda101/iron-man-suit-flight/releases/latest)。要自行编辑或从源码运行，请先取得 [jcp0072 的 Mark 7 源模型](https://www.cgtrader.com/free-3d-models/character/sci-fi-character/iron-man-mark-7-921b97bf-4e87-408e-99aa-6fc82c720e0a)。本工具适配 CGTrader 编号 5273371，依赖原文件的对象名、骨骼名和材质名。请保留原始命名和目录结构。

### 准备文件

在仓库外解压已授权的原始压缩包，选择包含 `IronMan.blend` 的目录。

```text
Iron Man Mark 7/
  IronMan.blend
  Texturas/
    Traje/
      *_BaseColor.1001.png
      …
```

建议使用 Blender 4.5.3 LTS 和 Python 3.11。Blender 使用内置的 Python 和 NumPy，外部 Python 用于整理材质并生成 GLB。下面的命令在仓库根目录执行，按实际位置修改素材和 Blender 路径。

```sh
python3 -m venv .venv
.venv/bin/python -m pip install "Pillow>=10" "numpy>=1.26"
.venv/bin/python Tools/mark7/convert.py \
  --source "$HOME/Downloads/Iron Man Mark 7" \
  --blender /Applications/Blender.app/Contents/MacOS/Blender
swift run SuitLab --model LocalAssets/Mark7/Mark7.glb
```

工具以离线模式运行 Blender，并关闭文件自动脚本。只打开来源可靠的文件。第一遍读取材质，第二遍将护甲绑定到 66 根骨骼上，每个顶点最多使用四个骨骼权重。掌心、足底、背部和胸口的七个推进挂点会写入清单。

- `Mark7.glb` 可在 SuitLab 或 Blender 打开，包含骨架、蒙皮和内嵌材质。预览使用标准 PBR 材质，发光效果会与游戏里的 Metal 渲染有所不同。
- `Suit.mesh`、`Suit.json` 和 `mk7-*.png` 采用游戏的 RAY2 格式。程序不改动已安装的游戏。
- 默认纹理边长为 896 像素。使用 `--size 512` 可以降低内存用量。
- 默认输出到 `LocalAssets/Mark7/`，已有目录不会被覆盖。再次导入时指定新路径，例如 `--output LocalAssets/Mark7-v2`，预览命令也要相应更改。输出目录必须位于 `LocalAssets/` 下或整个仓库以外。
- 如果出现缺少材质、未绑定顶点或骨骼不匹配的提示，请核对源模型编号、完整纹理和对象命名。

运行 `.venv/bin/python Tools/mark7/test_pipeline.py -v` 可以用合成数据检查骨架、材质、GLB 和文件隔离。此测试不需要下载原模型。

### 在 Blender 中编辑

转换成功后，下面的命令创建 `LocalAssets/Mark7.blend`。它会打包纹理，把七个推进挂点绑定到对应骨骼，箭头指向排气方向。已有文件会保留。重新生成时，在最后一行末尾追加 `-- --out LocalAssets/Mark7-v2.blend`。编辑副本不会自动更新飞行程序。

```sh
python3 Tools/check_asset.py --model LocalAssets/Mark7/Mark7.glb
/Applications/Blender.app/Contents/MacOS/Blender \
  --background --factory-startup --offline-mode --disable-autoexec \
  --python-exit-code 1 --python Tools/edit_mark7.py
```

本次验证覆盖合成 Blender 输入的双遍转换、游戏现用 Mark 7 数据导出的所有顶点、重新打开可编辑场景和手臂挂点跟随。未取得最初下载的原始压缩包，未对这份原始压缩包重跑完整转换。

Mark 7 作者为 **jcp0072 / @jordi_creates**，原模型标注为 [CGTrader Royalty Free License, No AI](https://www.cgtrader.com/pages/terms-and-conditions)。源文件、转换后的网格和贴图均请保留在本地。公开源码不含原始素材。体验版在应用内加载受保护的运行时数据。角色相关权利归各自权利人。

`Assets/Rig.json` 只保留了 [Bad boy for life / AnnonymousCreator 制作的角色骨架](https://sketchfab.com/3d-models/soldier-fully-rigged-character-d5ee1b51099741d2b5e4010f4f781263) 的改编数据，适用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。项目将骨骼改为米制站姿，调整腰部、关节驱动和手指支点。

## English

Use the [Apple Silicon player](https://github.com/Yolanda101/iron-man-suit-flight/releases/latest) for a ready-to-fly build. To edit the model or run the source build, obtain your own licensed copy of [Mark 7 by jcp0072](https://www.cgtrader.com/free-3d-models/character/sci-fi-character/iron-man-mark-7-921b97bf-4e87-408e-99aa-6fc82c720e0a). This importer expects CGTrader item 5273371 with its original object, bone and material names.

### Setup

Extract the archive outside the repository. Use the folder containing `IronMan.blend` and `Texturas/Traje/*.1001.png` as the source. The recommended versions are Blender 4.5.3 LTS and Python 3.11. Blender uses its own Python and NumPy. The external Python environment packs textures and writes the GLB. Run these commands in the repository root, adjusting both paths for your system.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install "Pillow>=10" "numpy>=1.26"
.venv/bin/python Tools/mark7/convert.py \
  --source "$HOME/Downloads/Iron Man Mark 7" \
  --blender /Applications/Blender.app/Contents/MacOS/Blender
swift run SuitLab --model LocalAssets/Mark7/Mark7.glb
```

The importer runs Blender offline with auto-execution disabled. Only open files you trust. The first pass reads the source materials. The second retargets armor to 66 joints, with up to four joint weights per vertex. The manifest includes seven propulsion sockets on the palms, soles, back and chest.

- Open `Mark7.glb` in SuitLab or Blender. It includes the rig, skinned geometry and embedded textures. Standard PBR emission can differ from the game's Metal shaders.
- The runtime files are `Suit.mesh`, `Suit.json` and `mk7-*.png`. The converter leaves installed games unchanged.
- Texture maps default to 896 pixels per side. Set `--size 512` for lower memory use.
- The default output is `LocalAssets/Mark7/`. The tool refuses existing destinations. For a second conversion, use a fresh path such as `--output LocalAssets/Mark7-v2` and update the preview path. Write under `LocalAssets/` or outside the repository.
- Missing maps, unbound vertices or unmapped bones usually indicate an incomplete texture set or a different source revision. Check the item number and original names.

Run `.venv/bin/python Tools/mark7/test_pipeline.py -v` for offline checks of skeleton metadata, texture packing, GLB encoding and output isolation using synthetic data.

### Edit in Blender

After conversion, run the following commands to create `LocalAssets/Mark7.blend` with packed textures and seven bone-parented arrows pointing along the exhaust axes. Existing files are preserved. For a new destination, append `-- --out LocalAssets/Mark7-v2.blend` to the last line. Edits do not automatically change the player.

```sh
python3 Tools/check_asset.py --model LocalAssets/Mark7/Mark7.glb
/Applications/Blender.app/Contents/MacOS/Blender \
  --background --factory-startup --offline-mode --disable-autoexec \
  --python-exit-code 1 --python Tools/edit_mark7.py
```

The checks covered a two-pass synthetic Blender conversion, every exported vertex of the current game asset, reopening the editable scene and testing a moving arm attachment. The original downloaded archive was unavailable for a fresh end-to-end conversion.

Mark 7 is by **jcp0072 / @jordi_creates** under the [CGTrader Royalty Free License, No AI](https://www.cgtrader.com/pages/terms-and-conditions). Keep the source and converted assets local. The source tree excludes the model. The player uses a protected runtime asset. No character rights are granted.

`Assets/Rig.json` contains adapted skeleton metadata from [Soldier fully rigged character by Bad boy for life / AnnonymousCreator](https://sketchfab.com/3d-models/soldier-fully-rigged-character-d5ee1b51099741d2b5e4010f4f781263), under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Changes include metre-scale retargeting, a standing bind pose and adjustments to the waist, joint drivers and finger pivots.
