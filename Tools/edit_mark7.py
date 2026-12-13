"""Build a fresh, editable Blender scene from your converted Mark 7 GLB. Run in background only."""
import argparse
from pathlib import Path
import os
import sys
import tempfile

import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_asset import ROOT, bone_key, check_asset, require


def vector(coords):
    # Game and GLB are Y-up. Blender's glTF importer maps +Z to -Y.
    x, y, z = coords
    return Vector((x, -z, y))


def build(model, target):
    if not bpy.app.background or bpy.data.filepath:
        raise RuntimeError("Open a fresh background session with --factory-startup")
    path = target.expanduser()
    if path.is_symlink() or path.exists():
        raise FileExistsError("Choose a new .blend filename")
    path = path.resolve()
    require(path.suffix.lower() == ".blend", "Expected --out ending in .blend")
    if ROOT in path.parents and ROOT / "LocalAssets" not in path.parents:
        raise ValueError("Inside the checkout, save edited models in LocalAssets/")

    model = model.expanduser().resolve()
    emitters = check_asset(model)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "Mark 7 · Workshop"
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1
    bpy.ops.import_scene.gltf(filepath=str(model), import_pack_images=True,
                              merge_vertices=False, bone_heuristic="TEMPERANCE")
    armature, = [obj for obj in scene.objects if obj.type == "ARMATURE"]
    meshes = [obj for obj in scene.objects if obj.type == "MESH"]
    bones = {bone_key(bone.name): bone.name for bone in armature.data.bones}
    require(len(bones) == 66 and len(meshes) >= 1, "Blender imported a different rig")
    require(all(obj.find_armature() == armature for obj in meshes), "Unbound armour mesh")
    require(all(len(m.data.polygons) for m in meshes), "Empty mesh")
    armature.data.display_type = "STICK"
    armature.show_in_front = False

    ports = bpy.data.collections.new("Flight outlets · reference only")
    scene.collection.children.link(ports)
    bpy.context.view_layer.update()
    for index, emitter in enumerate(emitters):
        name = f"{index+1:02d} {emitter['role']} · {emitter['bone']}"
        marker = bpy.data.objects.new(name, None)
        ports.objects.link(marker)
        marker.parent = armature
        marker.parent_type = "BONE"
        marker.parent_bone = bones[emitter["bone"]]
        marker.empty_display_type = "SINGLE_ARROW"
        marker.empty_display_size = max(0.055, 3.5 * emitter["radius"])
        marker["outlet"] = emitter["role"]
        marker["radius_m"] = emitter["radius"]
        marker["scale"] = emitter["scale"]
        marker["index"] = index
        marker.hide_render = True
        rotation = vector(emitter["exhaust"]).normalized().to_track_quat("Z", "Y")
        marker.matrix_world = Matrix.Translation(vector(emitter["origin"])) @ rotation.to_matrix().to_4x4()
    bpy.context.view_layer.update()
    for marker in ports.objects:
        reference = emitters[marker["index"]]
        direction = (marker.matrix_world.to_3x3() @ Vector((0, 0, 1))).normalized()
        require((marker.matrix_world.translation - vector(reference["origin"])).length < 0.0001,
                f"{marker.name} attachment moved")
        require(direction.dot(vector(reference["exhaust"])) > 0.999, f"{marker.name} points off-axis")
    bpy.ops.object.select_all(action="DESELECT")
    armature.select_set(True)
    bpy.context.view_layer.objects.active = armature
    for image in bpy.data.images:
        if image.type == "IMAGE" and not image.packed_file:
            image.pack()
    path.parent.mkdir(parents=True, exist_ok=True)
    # A new link makes the finished file visible in one operation and cannot
    # overwrite an existing user project, even if a second export raced us.
    with tempfile.TemporaryDirectory(dir=path.parent) as stage:
        complete = Path(stage) / path.name
        bpy.ops.wm.save_as_mainfile(filepath=str(complete), compress=True, copy=True)
        os.link(complete, path)
    print(f"Saved {path.name} with {len(bones)} bones and {len(ports.objects)} bone-parented flight outlets")


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--model", type=Path, default=ROOT / "LocalAssets" / "Mark7" / "Mark7.glb")
    args.add_argument("--out", type=Path, default=ROOT / "LocalAssets" / "Mark7.blend")
    options = args.parse_args(sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else [])
    build(options.model, options.out)
