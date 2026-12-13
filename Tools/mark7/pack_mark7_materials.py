#!/usr/bin/env python3
"""Pack the authored Mark 7 PNGs for RaymondAsset's RGBA8 texture arrays."""

import json

from PIL import Image


EMISSION = {
    "ojoscasco_2": [0.58, 1.04, 1.29],
    "propulsor_2": [0.42, 0.87, 1.16],
}
ALIASES = ({
    "name": "Mark7_ChestEmitter",
    "source": "propulsor_2",
    "chestGlow": True,
}, {
    "name": "Mark7_SoleEmitter",
    "source": "propulsor_2",
})
DEFAULT_COLOR = [0.035, 0.041, 0.048, 1.0]


def source_materials(report):
    """Match the visible suit armature's material slots in stable name order."""
    materials = {
        name
        for obj in report["objects"]
        if obj["type"] == "MESH"
        and obj.get("armature") == "rig_ironman"
        and not obj["hiddenFromRender"]
        for name in obj["materials"]
        if name
    }
    if not materials:
        raise ValueError("No renderable Mark 7 material slots found")
    return ["unassigned", *sorted(materials), *(alias["name"] for alias in ALIASES)]


def principled_values(record):
    nodes = record.get("principled", [])
    return nodes[0]["channels"] if nodes else {}


def read_map(directory, name, keys, size, mode, fill=None):
    for key in keys:
        if not name or any(x in name for x in ("/", "\\", "\x00")):
            raise ValueError("A material name must be one filename component")
        path = directory / f"{name}_{key}.1001.png"
        if path.is_symlink():
            raise ValueError("Linked material maps are not supported")
        if not path.is_file():
            continue
        with Image.open(path) as image:
            # Base colour stays sRGB. Other maps are resized as raw data.
            image = image.convert(mode).resize(size, Image.Resampling.LANCZOS)
            image.info.clear()
            return image
    if fill is None:
        return None
    return Image.new(mode, size, fill)


def byte(value):
    return round(255 * max(0, min(1, value)))


def pack_layer(directory, output, name, record, size, layer):
    channels = principled_values(record)
    color = read_map(directory, name, ("BaseColor",), size, "RGBA")
    if color is None and record.get("images"):
        raise ValueError(f"Missing the authored BaseColor for {name}")
    factor = [1, 1, 1, 1] if color is not None else channels.get("Base Color", DEFAULT_COLOR)
    if color is None:
        color = Image.new("RGBA", size, (255, 255, 255, 255))
    normal = read_map(directory, name, ("Normal",), size, "RGBA", (128, 128, 255, 255))
    ao = read_map(directory, name, ("AmbientOcclusion", "AO"), size, "L", 255)
    roughness = read_map(directory, name, ("Roughness",), size, "L", byte(channels.get("Roughness", 0.62)))
    metallic = read_map(directory, name, ("Metallic",), size, "L", byte(channels.get("Metallic", 0.18)))
    glow = EMISSION.get(name)
    amount = channels.get("Emission Strength", 0)
    emission_color = channels.get("Emission Color", [1, 1, 1])[:3]
    radiant = amount > 0 and any(emission_color)
    emissive_mask = Image.new("L", size, 255) if glow else read_map(
        directory, name, ("Emissive", "Emission"), size, "L", 255 if radiant else 0
    )
    if not glow and emissive_mask.getextrema()[1]:
        glow = [value * max(1, amount) for value in emission_color]
    surface = Image.merge("RGBA", (ao, roughness, metallic, emissive_mask))
    maps = {"color": color, "normal": normal, "surface": surface}
    paths = {}
    for kind, image in maps.items():
        filename = f"mk7-{layer:02d}-{kind}.png"
        image.save(output / filename, optimize=False, compress_level=6)
        paths[kind] = filename
    material = {"name": name, **paths, "factor": factor, "glossiness": 1}
    if glow:
        material["emission"] = glow
    return material


def pack(directory, report, output, size):
    by_name = {material["name"]: material for material in report["materials"]}
    ordered = source_materials(report)
    aliases = {alias["name"]: alias for alias in ALIASES}
    output.mkdir(mode=0o700, exist_ok=False)
    materials = []
    sources = {}
    for index, name in enumerate(ordered):
        alias = aliases.get(name)
        source = alias["source"] if alias else name
        if source not in sources:
            if source != "unassigned" and source not in by_name:
                raise ValueError(f"No Blender metadata for {source}")
            sources[source] = pack_layer(directory, output, source, by_name.get(source, {}), size, index)
        material = {**sources[source], "name": name}
        if alias and alias.get("chestGlow"):
            material["chestGlow"] = True
        materials.append(material)
    (output / "materials.json").write_text(json.dumps(materials, indent=2, allow_nan=False) + "\n")
    return len(materials)
