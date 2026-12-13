"""Write a local, skinned glTF 2.0 preview from this converter's staged RAY2 output."""

import hashlib
from io import BytesIO
import json
from pathlib import Path
import struct

import numpy as np
from PIL import Image


class Preview:
    def __init__(self):
        self.binary = bytearray()
        self.views = []
        self.accessors = []
        self.textures = []
        self.images = []
        self.known_maps = {}

    def buffer_view(self, data):
        index = len(self.views)
        self.views.append({"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(data)})
        self.binary.extend(data)
        self.binary.extend(b"\0" * (-len(self.binary) % 4))
        return index

    def accessor(self, matrix, kind, component=5126, bounds=False):
        dtype = {5126: "<f4", 5125: "<u4", 5123: "<u2"}[component]
        accessor = dict(bufferView=self.buffer_view(matrix.astype(dtype, copy=False).tobytes()),
                        componentType=component, count=len(matrix), type=kind)
        if bounds:
            accessor.update(min=matrix.min(axis=0).tolist(), max=matrix.max(axis=0).tolist())
        self.accessors.append(accessor)
        return len(self.accessors) - 1

    def texture(self, folder, name, mask=False):
        key = (name, mask)
        path = folder / name
        if Path(name).name != name or path.is_symlink() or path.suffix != ".png":
            raise ValueError("Expected a local packed PNG")
        if key not in self.known_maps:
            if mask:
                out = BytesIO()
                with Image.open(path) as source:
                    alpha = source.getchannel("A")
                    Image.merge("RGB", (alpha, alpha, alpha)).save(out, format="PNG")
                data = out.getvalue()
            else:
                data = path.read_bytes()
            self.known_maps[key] = len(self.textures)
            self.textures.append({"source": len(self.images)})
            self.images.append({"bufferView": self.buffer_view(data), "mimeType": "image/png"})
        return {"index": self.known_maps[key]}

    def material(self, folder, source):
        surface = self.texture(folder, source["surface"])
        pbr = dict(baseColorTexture=self.texture(folder, source["color"]),
                   baseColorFactor=[max(0, min(1, x)) for x in source["factor"]],
                   metallicRoughnessTexture=surface)
        result = dict(name=source["name"], pbrMetallicRoughness=pbr,
                      normalTexture=self.texture(folder, source["normal"]), occlusionTexture=surface)
        if "emission" in source:
            # The runtime stores a single glow mask in the surface texture's alpha.
            strength = max(1, *source["emission"])
            result.update(emissiveTexture=self.texture(folder, source["surface"], mask=True),
                          emissiveFactor=[max(0, x / strength) for x in source["emission"]])
        return result

    def primitive(self, records, material):
        n = len(records)
        attrs = {
            "POSITION": self.accessor(records[:, :3], "VEC3", bounds=True),
            "NORMAL": self.accessor(records[:, 4:7], "VEC3"),
            "TEXCOORD_0": self.accessor(records[:, 8:10], "VEC2"),
            "JOINTS_0": self.accessor(records[:, 12:16], "VEC4", 5123),
            "WEIGHTS_0": self.accessor(records[:, 16:20], "VEC4"),
        }
        return dict(attributes=attrs, material=material, mode=4,
                    indices=self.accessor(np.arange(n, dtype="<u4"), "SCALAR", 5125))

    def skeleton(self, bones):
        # The game stores world bind pivots. glTF needs local translations and
        # column-major inverse bind transforms for the same rest-space vertices.
        nodes = []
        inverse = np.tile(np.eye(4, dtype="<f4"), (len(bones), 1, 1))
        pivots = np.array([b["pivot"] for b in bones], dtype="<f4")
        for i, bone in enumerate(bones):
            parent = bone["parent"]
            shift = pivots[i]
            if i:
                if not 0 <= parent < i:
                    raise ValueError("Expected a parent-first skeleton")
                shift = shift - pivots[parent]
                nodes[parent].setdefault("children", []).append(i)
            inverse[i, 3, :3] = -pivots[i]
            nodes.append(dict(name=bone["name"] or "Root", translation=shift.tolist()))
        skin = dict(skeleton=0, joints=list(range(len(bones))),
                    inverseBindMatrices=self.accessor(inverse, "MAT4"))
        return nodes, skin

    def write(self, destination, primitives, materials, manifest):
        nodes, skin = self.skeleton(manifest["bones"])
        nodes.append(dict(name="Mark 7", mesh=0, skin=0))
        document = dict(
            asset=dict(version="2.0", generator="Suit Flight", copyright="Mark 7 by jcp0072 / @jordi_creates",
                       extras=dict(source=manifest["source"], rig=manifest.get("rigSource"))),
            scene=0, scenes=[dict(nodes=[0, len(nodes) - 1])], nodes=nodes, skins=[skin],
            meshes=[dict(primitives=primitives)], materials=materials, textures=self.textures,
            images=self.images, accessors=self.accessors, bufferViews=self.views,
            buffers=[dict(byteLength=len(self.binary))],
        )
        text = json.dumps(document, separators=(",", ":"), allow_nan=False).encode()
        text += b" " * (-len(text) % 4)
        with destination.open("xb") as handle:
            handle.write(struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(self.binary)))
            handle.write(struct.pack("<I4s", len(text), b"JSON"))
            handle.write(text)
            handle.write(struct.pack("<I4s", len(self.binary), b"BIN\0"))
            handle.write(self.binary)


def export_preview(folder, destination):
    manifest = json.loads((folder / "Suit.json").read_text())
    payload = (folder / "Suit.mesh").read_bytes()
    count = manifest["vertices"]
    if (manifest["stride"] != 80 or count <= 0 or count % 3 or len(payload) != 8 + count * 80
            or payload[:8] != struct.pack("<4sI", b"RAY2", count)
            or hashlib.sha256(payload).hexdigest() != manifest["runtimeSHA256"]):
        raise ValueError("Mesh integrity check failed")
    vertices = np.frombuffer(payload, dtype="<f4", offset=8).reshape(count, 20)
    layers = vertices[:, 10]
    joints = vertices[:, 12:16]
    weights = vertices[:, 16:20]
    if (not np.isfinite(vertices).all() or (joints < 0).any()
            or (joints >= len(manifest["bones"])).any() or (joints != np.floor(joints)).any()
            or (weights < 0).any() or not np.allclose(weights.sum(axis=1), 1, atol=1e-5)):
        raise ValueError("Invalid positions or bone influences")
    if ((layers != np.floor(layers)).any() or (layers < 0).any()
            or (layers >= len(manifest["materials"])).any()
            or (layers.reshape(-1, 3) != layers[::3, None]).any()):
        raise ValueError("Invalid triangle material")
    preview = Preview()
    materials = []
    primitives = []
    for layer in np.unique(layers).astype(int):
        materials.append(preview.material(folder, manifest["materials"][layer]))
        primitives.append(preview.primitive(vertices[layers == layer], len(materials) - 1))
    preview.write(destination, primitives, materials, manifest)
