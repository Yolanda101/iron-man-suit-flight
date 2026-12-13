"""Offline smoke checks using synthetic triangles and textures. No model purchase needed."""

import hashlib
import json
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

from convert import ROOT, convert, output_path
from pack_mark7_materials import pack, read_map
from preview_glb import export_preview


class PipelineTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)

    def test_skeleton(self):
        bones = json.loads((ROOT / "Assets/Rig.json").read_text())["bones"]
        self.assertEqual(len({b["name"] for b in bones}), 66)
        self.assertEqual(bones[0]["parent"], -1)
        self.assertTrue(all(0 <= b["parent"] < i for i, b in enumerate(bones) if i))

    def test_private_outputs(self):
        with self.assertRaises(ValueError):
            output_path(ROOT / "Assets" / "Export")
        with self.assertRaises(ValueError):
            output_path(self.work)
        linked = self.work / "Alias"
        linked.symlink_to(ROOT / "Tools")
        with self.assertRaises(ValueError):
            output_path(linked / "Export")
        with self.assertRaises(ValueError):
            read_map(self.work, "../external", ("BaseColor",), (4, 4), "RGBA")

    def test_failed_conversion_leaves_no_output(self):
        maps = self.work / "Texturas" / "Traje"
        maps.mkdir(parents=True)
        (maps / "test.1001.png").touch()
        (self.work / "IronMan.blend").touch()
        with TemporaryDirectory() as root:
            destination = Path(root) / "Output"
            with patch("convert.shutil.which", return_value="blender"), \
                    patch("convert.subprocess.run", side_effect=OSError("test")) as run:
                with self.assertRaises(OSError):
                    convert(self.work, "blender", destination, 512)
                args = run.call_args.args[0]
                for flag in ("--disable-autoexec", "--offline-mode"):
                    self.assertLess(args.index(flag), args.index(str(self.work / "IronMan.blend")))
                self.assertFalse(destination.exists())
                self.assertEqual(list(Path(root).iterdir()), [])

    def test_packed_maps_and_glb(self):
        for channel, value in (("AmbientOcclusion", 200), ("Roughness", 64), ("Metallic", 245)):
            Image.new("L", (4, 4), value).save(self.work / f"plate_{channel}.1001.png")
        directory = self.work / "output"
        report = dict(objects=[dict(type="MESH", armature="rig_ironman", hiddenFromRender=False,
                                    materials=["plate", "propulsor_2"])],
                      materials=[dict(name="plate"), dict(name="propulsor_2")])
        pack(self.work, report, directory, (4, 4))
        materials = json.loads((directory / "materials.json").read_text())
        names = [m["name"] for m in materials]
        plate = names.index("plate")
        with Image.open(directory / materials[plate]["surface"]) as image:
            self.assertEqual(image.getpixel((0, 0)), (200, 64, 245, 0))
        self.assertEqual(materials[names.index("Mark7_ChestEmitter")]["color"],
                         materials[names.index("propulsor_2")]["color"])
        rows = np.zeros((3, 20), dtype="<f4")
        rows[1, 0] = rows[2, 1] = rows[:, 6] = rows[:, 16] = 1
        rows[:, 10] = plate
        data = struct.pack("<4sI", b"RAY2", 3) + rows.tobytes()
        (directory / "Suit.mesh").write_bytes(data)
        manifest = dict(vertices=3, stride=80, runtimeSHA256=hashlib.sha256(data).hexdigest(),
                        source={}, bones=[dict(parent=-1, name="", pivot=[0, 0, 0])], materials=materials)
        (directory / "Suit.json").write_text(json.dumps(manifest))
        glb = directory / "preview.glb"
        export_preview(directory, glb)
        raw = glb.read_bytes()
        self.assertEqual(struct.unpack_from("<4sII", raw), (b"glTF", 2, len(raw)))
        text_size = struct.unpack_from("<I", raw, 12)[0]
        document = json.loads(raw[20:20 + text_size])
        self.assertEqual(document["skins"][0]["joints"], [0])
        self.assertTrue(all("bufferView" in im for im in document["images"]))
        with self.assertRaises(FileExistsError):
            export_preview(directory, glb)
        (directory / "Suit.mesh").write_bytes(data[:-1])
        with self.assertRaises(ValueError):
            export_preview(directory, directory / "invalid.glb")


if __name__ == "__main__":
    unittest.main()
