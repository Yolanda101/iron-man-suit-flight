"""Retarget Jordi's Mark 7 Blender rig into the game's Raymond skin format.

Use Blender in offline background mode with Python auto-execution disabled. The
official .blend is read in place. Material layers and the candidate output live
in a staging directory; this tool does not update installed game files.
"""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import struct
import sys

import bpy
from mathutils import Matrix, Vector
import numpy as np


ROOT = Path(__file__).resolve().parents[2]
SOURCE_ARMATURE = 'rig_ironman'
MODEL_ID = '5273371'
VERTEX = struct.Struct('<20f')
MODEL_HEIGHT = 1.763
FOOT_MINIMUM = -0.04349
HELMET_CROWN = 2.13004
SCALE = MODEL_HEIGHT / (HELMET_CROWN - FOOT_MINIMUM)
UP = Vector((0, 0, 1))
FORWARD = Vector((0, -1, 0))
DIGITS = {
    'indice': 'Index', 'medio': 'Middle', 'anular': 'Ring',
    'meñique': 'Pinky', 'pulgar': 'Thumb',
}
KNEE_LINKS = {'Cube.035': 'R', 'Cube.036': 'R', 'Cube.042': 'L', 'Cube.045': 'L'}
SOLE_DISCS = {'Cylinder.004': 'R', 'Cylinder.010': 'L'}
SOURCE_URL = ('https://www.cgtrader.com/free-3d-models/character/sci-fi-character/'
              'iron-man-mark-7-921b97bf-4e87-408e-99aa-6fc82c720e0a')


def game(value):
    return [float(value.x), float(value.z), float(-value.y)]


def blender(x, y, z):
    return Vector((x, -z, y))


def limb_frame(direction, forward):
    axis = direction.normalized()
    front = (forward - axis * forward.dot(axis)).normalized()
    right = axis.cross(front).normalized()
    return Matrix((right, axis, front)).transposed()


def hand_frame(fingers, normal):
    normal = normal.normalized()
    fingers = (fingers - normal * fingers.dot(normal)).normalized()
    return Matrix((normal, fingers, normal.cross(fingers))).transposed()


def affine(linear, source, destination):
    transform = linear.to_4x4()
    transform.translation = destination - linear @ source
    return transform


def fit_segment(start, end, target_start, target_end):
    source = end - start
    target = target_end - target_start
    local = Matrix.Diagonal((SCALE, target.length / source.length, SCALE))
    linear = limb_frame(target, FORWARD) @ local @ limb_frame(source, FORWARD).transposed()
    return affine(linear, start, target_start)


def source_palm_planes(rig):
    depsgraph = bpy.context.evaluated_depsgraph_get()
    obj = bpy.data.objects['Circle.001'].evaluated_get(depsgraph)
    mesh = obj.to_mesh(preserve_all_data_layers=True, depsgraph=depsgraph)
    mesh.calc_loop_triangles()
    in_rig = rig.matrix_world.inverted() @ obj.matrix_world
    points = {'L': [], 'R': []}
    for t in mesh.loop_triangles:
        if mesh.materials[t.material_index].name == 'propulsor_2':
            for index in t.vertices:
                p = in_rig @ mesh.vertices[index].co
                points['L' if p.x > 0 else 'R'].append(p)
    planes = {side: plate_measurement(points[side], Vector((-sign, 0, 0)))[1]
              for side, sign in (('L', 1), ('R', -1))}
    obj.to_mesh_clear()
    return planes


def anatomical_fits(rig):
    palms = source_palm_planes(rig)
    origin = Vector((0, 0, 0))
    torso = affine(Matrix.Diagonal((SCALE, SCALE, SCALE)), origin, -FOOT_MINIMUM * SCALE * UP)
    mapping = {'spine': 'Hips', 'abdomen': 'Spine', 'torso': 'Spine2',
               'cabeza': 'Head', 'mascara': 'Head'}
    transforms = dict.fromkeys(mapping, torso)
    fingers = {}
    for suffix, side, sign in (('L', 'Left', 1), ('R', 'Right', -1)):
        def named(label):
            return label + '.' + suffix

        def joint(label):
            return rig.data.bones[named(label)].head_local.copy()

        shoulder = blender(sign * .205, 1.38, 0)
        elbow = blender(sign * .255, 1.105, 0)
        wrist = blender(sign * .275, .865, 0)
        hip = blender(sign * .095, .92, 0)
        knee = blender(sign * .100, .505, .015)
        ankle = blender(sign * .100, .105, .025)
        upper_arm = fit_segment(joint('brazo1'), joint('brazo2'), shoulder, elbow)
        forearm = fit_segment(joint('brazo2'), joint('mano'), elbow, wrist)
        thigh = fit_segment(joint('pierna1'), joint('pierna2'), hip, knee)
        shin = fit_segment(joint('pierna2'), joint('pie'), knee, ankle)
        foot_ratio = ankle.z / (joint('pie').z - FOOT_MINIMUM)
        foot = affine(Matrix.Diagonal((SCALE, SCALE, foot_ratio)), joint('pie'), ankle)

        # Align the palm jet with the retargeted forearm.
        source_fingers = joint('medio1') - joint('mano')
        target_normal = blender(-sign, -.19, 0).normalized()
        hand = affine(
            hand_frame(wrist - elbow, target_normal) @
            hand_frame(source_fingers, palms[suffix]).transposed() * (SCALE * .88),
            joint('mano'), wrist,
        )
        for source, target, transform in (
            ('brazo1', 'Arm', upper_arm), ('brazo2', 'ForeArm', forearm),
            ('hombro', 'Arm', upper_arm), ('mano', 'Hand', hand),
            ('cubre_mano', 'Hand', hand), ('cubre_muñeca', 'ForeArm', forearm),
            ('pierna1', 'UpLeg', thigh), ('pierna2', 'Leg', shin),
            ('pie', 'Foot', foot), ('puntera', 'ToeBase', foot),
            ('lev_del1', 'Leg', shin), ('lev_del2', 'Leg', shin), ('lev_talon', 'Leg', shin),
        ):
            mapping[named(source)] = side + target
            transforms[named(source)] = transform
        for source_digit, digit in DIGITS.items():
            count = 2 if digit == 'Thumb' else 3
            for number in range(1, count + 1):
                source_name = named(f'{source_digit}{number}')
                target_name = f'{side}Hand{digit}{number}'
                mapping[source_name] = target_name
                transforms[source_name] = hand
                source = rig.data.bones[source_name]
                start, end = hand @ source.head_local, hand @ source.tail_local
                axis = (end - start).cross(target_normal).normalized()
                fingers[target_name] = {'pivot': game(start), 'axis': game(axis)}

    unmatched = set(rig.data.bones.keys()) - mapping.keys()
    if unmatched:
        raise ValueError(f'Unmapped Mark 7 bones: {sorted(unmatched)}')
    return mapping, transforms, fingers


def influence_data(obj, mesh, mapping, transforms, indices):
    fallback = f'pierna2.{KNEE_LINKS[obj.name]}' if obj.name in KNEE_LINKS else None
    groups = {g.index: g.name for g in obj.vertex_groups if g.name in mapping}
    skin = []
    for vertex in mesh.vertices:
        weights = [(groups[w.group], w.weight) for w in vertex.groups
                   if w.group in groups and w.weight > 1e-6]
        if not weights:
            if fallback is None:
                raise ValueError(f'{obj.name}: unbound Mark 7 vertex {vertex.index}')
            weights = [(fallback, 1.)]
        total = sum(weight for _, weight in weights)
        fit = Matrix(((0., 0., 0., 0.),) * 4)
        destination = Counter()
        for name, weight in weights:
            fit += transforms[name] * (weight / total)
            destination[indices[mapping[name]]] += weight
        strongest = sorted(destination.items(), key=lambda pair: (-pair[1], pair[0]))[:4]
        strength = sum(weight for _, weight in strongest)
        joints = [index for index, _ in strongest]
        values = [weight/strength for _, weight in strongest]
        joints += [0] * (4 - len(joints))
        values += [0.] * (4 - len(values))
        skin.append((fit, joints, values))
    return skin


def plate_measurement(points, expected):
    cloud = np.array(points, dtype=np.float64)
    centre = cloud.mean(axis=0)
    _, _, rotation = np.linalg.svd(cloud - centre, full_matrices=False)
    normal = Vector(rotation[-1])
    if normal.dot(expected) < 0:
        normal.negate()
    diff = cloud - centre
    radius = float(np.quantile(np.linalg.norm(diff - np.outer(diff @ np.array(normal), normal), axis=1), .91))
    return Vector(centre), normal, radius


def emitter(role, bone, centre, normal, radius, scale):
    return dict(role=role, bone=bone, origin=game(centre + normal * .002),
                exhaust=game(normal.normalized()), radius=radius, scale=scale)


def attachment_points(samples):
    emitters = []
    centre, normal, radius = plate_measurement(samples['chest'], FORWARD)
    emitters.append(emitter('chest', 'Spine2', centre, normal, radius, 1.))
    for suffix, side, sign in (('L', 'Left', 1), ('R', 'Right', -1)):
        inward = blender(-sign, -.19, 0).normalized()
        centre, normal, radius = plate_measurement(samples['palm' + suffix], inward)
        emitters.append(emitter('palm', side + 'Hand', centre, normal, radius, 1.))
        centre, normal, radius = plate_measurement(samples['sole' + suffix], -UP)
        emitters.append(emitter('sole', side + 'Foot', centre, normal, radius, 1.))
        rear = [p for p in samples['back'] if p.x * sign > .058]
        cutoff = np.quantile([p.y for p in rear], .76)
        rear = [p for p in rear if p.y >= cutoff]
        centre = sum(rear, Vector((0, 0, 0))) / len(rear)
        emitters.append(emitter('back', 'Spine2', centre, Vector((0, .96, -.28)), .020, .72))

    return emitters


def material_for(name, source, p, source_normal):
    if name == 'Circle.002' and source == 'propulsor_2':
        return 'Mark7_ChestEmitter'
    if name in SOLE_DISCS:
        dx = p.x - (.18355 if name == 'Cylinder.010' else -.18281)
        dy = p.y - .07207
        if p.z < -.028 and source_normal.z < -.60 and dx*dx+dy*dy < .022**2:
            return 'Mark7_SoleEmitter'
    return source


def encode_geometry(rig, mappings, transforms, indices, layers):
    depsgraph = bpy.context.evaluated_depsgraph_get()
    inverse_rig = rig.matrix_world.inverted()
    chunks = bytearray()
    samples = {key: [] for key in ('chest', 'palmL', 'palmR', 'soleL', 'soleR', 'back')}
    minimum, maximum, count = float('inf'), -float('inf'), 0
    for obj in bpy.context.scene.objects:
        if obj.type != 'MESH' or obj.hide_render or (obj.parent != rig and obj.find_armature() != rig):
            continue
        evaluated = obj.evaluated_get(depsgraph)
        mesh = evaluated.to_mesh(preserve_all_data_layers=True, depsgraph=depsgraph)
        mesh.calc_loop_triangles()
        source_matrix = inverse_rig @ evaluated.matrix_world
        input_skin = influence_data(evaluated, mesh, mappings, transforms, indices)
        uv = mesh.uv_layers.active.data if mesh.uv_layers.active else None
        world = [source_matrix @ v.co for v in mesh.vertices]
        fitted = [fit @ p for (fit, _, _), p in zip(input_skin, world)]
        normals = [(fit @ source_matrix).to_3x3().inverted().transposed() for fit, _, _ in input_skin]
        original_normal = source_matrix.to_3x3().inverted().transposed()
        for triangle in mesh.loop_triangles:
            material = mesh.materials[triangle.material_index] if triangle.material_index < len(mesh.materials) else None
            name = material.name if material else 'unassigned'
            tri_p = sum((world[i] for i in triangle.vertices), Vector((0, 0, 0))) / 3
            tri_n = (original_normal @ triangle.normal).normalized()
            layer_name = material_for(obj.name, name, tri_p, tri_n)
            if layer_name not in layers:
                raise ValueError(f'Missing material {layer_name!r} used by {obj.name}')
            for loop in triangle.loops:
                index = mesh.loops[loop].vertex_index
                _, joints, weights = input_skin[index]
                point = fitted[index]
                normal = (normals[index] @ mesh.corner_normals[loop].vector).normalized()
                if normal.length_squared < .9:
                    normal = (normals[index] @ triangle.normal).normalized()
                u, v = uv[loop].uv if uv else (.5, .5)
                chunks.extend(VERTEX.pack(*game(point), 1., *game(normal), 0.,
                                          u, 1-v, layers[layer_name], 2., *joints, *weights))
                if obj.name == 'Circle.002' and name == 'propulsor_2':
                    samples['chest'].append(point)
                if obj.name == 'Circle.001' and name == 'propulsor_2':
                    samples['palmL' if point.x > 0 else 'palmR'].append(point)
                if obj.name in SOLE_DISCS and world[index].z < -.033:
                    samples['sole' + SOLE_DISCS[obj.name]].append(point)
                if obj.name == 'propulsor.002':
                    samples['back'].append(point)
                count += 1
                minimum, maximum = min(minimum, point.z), max(maximum, point.z)
        evaluated.to_mesh_clear()
    if not count or abs(minimum) > .03 or not 1.72 <= maximum - minimum <= 1.81:
        raise ValueError(f'Invalid Mark 7 bounds: {count} vertices, {minimum:.3f} to {maximum:.3f}m')
    for role, points in samples.items():
        if len(points) < 12:
            raise ValueError(f'Missing fitted emitter surface {role}')
    return b'RAY2' + struct.pack('<I', count) + chunks, samples, minimum, maximum


def write_material_profile(destination):
    objects = []
    for obj in bpy.context.scene.objects:
        if obj.type != 'MESH':
            continue
        rig = obj.find_armature()
        objects.append(dict(type='MESH', armature=rig.name if rig else None,
                            hiddenFromRender=obj.hide_render,
                            materials=[m.name if m else None for m in obj.data.materials]))
    materials = []
    for material in bpy.data.materials:
        nodes = material.node_tree.nodes if material.use_nodes and material.node_tree else []
        images = [node.image.name for node in nodes if node.type == 'TEX_IMAGE' and node.image]
        shaders = []
        for node in nodes:
            if node.type != 'BSDF_PRINCIPLED':
                continue
            channels = {}
            for name in ('Base Color', 'Metallic', 'Roughness', 'Emission Color', 'Emission Strength'):
                field = node.inputs[name]
                value = field.default_value
                channels[name] = [round(item, 7) for item in value] if field.type == 'RGBA' else round(value, 7)
            shaders.append(dict(channels=channels))
        materials.append(dict(name=material.name, images=images, principled=shaders))
    destination.write_text(json.dumps(dict(objects=objects, materials=materials), indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', type=Path, help='Write the source material profile without exporting geometry')
    parser.add_argument('materials', type=Path, nargs='?', help='Ordered JSON list of packaged material definitions')
    parser.add_argument('output', type=Path, nargs='?', help='Existing candidate directory containing the textures')
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
    if args.profile:
        if args.materials or args.output:
            parser.error('Material profiling and mesh export use separate invocations')
        if args.profile.exists() or args.profile.is_symlink():
            parser.error('Material profile already exists')
        write_material_profile(args.profile)
        return
    if not args.materials or not args.output:
        parser.error('Mesh export requires the packed material manifest and its staging directory')
    materials = json.loads(args.materials.read_text())
    layers = {row['name']: index for index, row in enumerate(materials)}
    if len(layers) != len(materials):
        raise ValueError('Duplicate material layers')
    runtime_path = args.output / 'Suit.mesh'
    definition_path = args.output / 'Suit.json'
    if any(p.exists() or p.is_symlink() for p in (runtime_path, definition_path)):
        raise ValueError('Choose an unpublished staging directory')
    reference = json.loads((ROOT / 'Assets/Rig.json').read_text())
    bones = reference['bones']
    if len(bones) != 66 or len({b['name'] for b in bones}) != len(bones):
        raise ValueError('Expected the bundled 66-joint suit skeleton')
    indices = {b['name']: index for index, b in enumerate(bones)}
    rig = bpy.data.objects[SOURCE_ARMATURE]
    rig.data.pose_position = 'REST'
    bpy.context.view_layer.update()
    mappings, transforms, fingers = anatomical_fits(rig)
    for bone in bones:
        if bone['name'] in fingers:
            bone.update(fingers[bone['name']])
    mesh, samples, low, high = encode_geometry(rig, mappings, transforms, indices, layers)
    emitters = attachment_points(samples)
    definition = dict(
        vertices=(len(mesh)-8)//VERTEX.size, stride=VERTEX.size, bones=bones, materials=materials,
        emitters=emitters, heightMetres=high-low,
        runtimeSHA256=hashlib.sha256(mesh).hexdigest(),
        rigSource=reference['attribution'],
        source=dict(creator='jcp0072 / @jordi_creates', id=MODEL_ID,
                    license='CGTrader Royalty Free License, No AI', url=SOURCE_URL),
    )
    runtime_path.write_bytes(mesh)
    definition_path.write_text(json.dumps(definition, indent=2) + '\n')
    print(f'Packed {definition["vertices"]//3:,} Mark 7 triangles, {len(materials)} materials, '
          f'{high-low:.3f} m and {len(emitters)} measured emitter sockets')


if __name__ == '__main__':
    main()
