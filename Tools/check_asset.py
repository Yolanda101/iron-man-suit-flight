"""Offline checks for the flight skeleton and optional local Mark 7 conversion. Python 3.9+, no packages."""
import argparse
import json
import math
from collections import Counter
from pathlib import Path
from struct import Struct, unpack_from

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Assets"


def bone_key(name):
    return "" if name == "Root" else name


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_rig():
    bones = json.loads((ASSETS / "Rig.json").read_text())["bones"]
    require(len(bones) == len({b["name"] for b in bones}) == 66, "Joint count")
    for i, bone in enumerate(bones):
        require(bone["parent"] == -1 if not i else 0 <= bone["parent"] < i, "Invalid joint parent")
        require(len(bone["pivot"]) == 3 and all(math.isfinite(x) for x in bone["pivot"]), "Rig pivot")
    print("Flight rig: 66 joints, connected tree, finite bind pivots")
    return bones


def check_asset(model):
    bones = check_rig()
    metadata = json.loads(model.with_name("Suit.json").read_text())
    emitters = metadata["emitters"]
    require([b["name"] for b in bones] == [b["name"] for b in metadata["bones"]], "Rig order")
    blob = model.read_bytes()
    magic, version, size, header, tag = unpack_from("<4s4I", blob)
    require((magic, version, size, tag) == (b"glTF", 2, len(blob), 0x4E4F534A), "Invalid GLB header")
    doc = json.loads(blob[20:20+header])
    size, kind = unpack_from("<II", blob, 20 + header)
    binary = memoryview(blob)[28+header:]
    require(kind == 0x004E4942 and len(binary) == size, "Missing GLB binary chunk")
    require(len(doc["buffers"]) == 1 and "uri" not in doc["buffers"][0], "External buffer")
    for image in doc["images"]:
        require("uri" not in image and "bufferView" in image, "External texture")
        view = doc["bufferViews"][image["bufferView"]]
        start = view.get("byteOffset", 0)
        require(0 <= start < start+view["byteLength"] <= len(binary), "Truncated texture")

    def rows(index, kind, size):
        acc = doc["accessors"][index]
        view = doc["bufferViews"][acc["bufferView"]]
        require(acc["type"] == kind and view["buffer"] == 0, "Unexpected vertex layout")
        fmt = Struct("<" + str(size) + {5121: "B", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]])
        stride = view.get("byteStride", fmt.size)
        start = view.get("byteOffset", 0)
        offset = start + acc.get("byteOffset", 0)
        end = offset + stride * (acc["count"]-1) + fmt.size
        require(0 <= start <= offset < end <= start+view["byteLength"] <= len(binary),
                "Attribute extends past its buffer")
        return (fmt.unpack_from(binary, offset + i*stride) for i in range(acc["count"]))

    skin, = doc["skins"]
    joints = [bone_key(doc["nodes"][j]["name"]) for j in skin["joints"]]
    require(len(joints) == len(bones) == 66 and len(set(joints)) == 66, "Expected 66 unique joints")
    require(set(joints) == {b["name"] for b in bones}, "Rig and GLB disagree")
    require(Counter(e["role"] for e in emitters) == dict(palm=2, sole=2, back=2, chest=1), "Outlet count")
    for e in emitters:
        require(e["bone"] in joints and all(math.isfinite(v) for v in e["origin"])
                and abs(math.hypot(*e["exhaust"]) - 1) < 1e-4, "Invalid emitter")
    require(len(list(rows(skin["inverseBindMatrices"], "MAT4", 16))) == len(joints), "Bind pose")
    triangles = 0
    for mesh in doc["meshes"]:
        for part in mesh["primitives"]:
            attr = part["attributes"]
            count = doc["accessors"][attr["POSITION"]]["count"]
            require(all(doc["accessors"][attr[k]]["count"] == count
                        for k in ("NORMAL", "TEXCOORD_0", "JOINTS_0", "WEIGHTS_0")), "Attribute count")
            require(all(0 <= min(indices) and max(indices) < len(joints)
                        for indices in rows(attr["JOINTS_0"], "VEC4", 4)), "Invalid joint index")
            require(all(min(w) >= 0 and abs(sum(w)-1) < 0.0002
                        for w in rows(attr["WEIGHTS_0"], "VEC4", 4)), "Skin weights do not sum to one")
            indices = part["indices"]
            n = doc["accessors"][indices]["count"]
            require(n % 3 == 0 and all(v < count for v, in rows(indices, "SCALAR", 1)), "Bad triangle")
            triangles += n // 3

    sizes = (len(doc["meshes"]), triangles, len(doc["materials"]), len(doc["images"]))
    require(triangles > 0 and triangles*3 == metadata["vertices"], "Unexpected triangle count")
    print("Mark 7: %d meshes, %d triangles, %d materials, %d textures, 66 joints, 7 outlets" % sizes)
    return emitters


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--model", type=Path, help="Path to a local Mark7.glb next to its Suit.json")
    options = cli.parse_args()
    if options.model:
        check_asset(options.model)
    else:
        check_rig()
