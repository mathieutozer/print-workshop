"""blender_scene.py - The owner's Blender scene, with the parts linked in

Run by a project's make blend (the first time) or make scene, inside Blender:

    Blender -b --factory-startup -P kit/blender_scene.py -- scene.blend out/parts.blend

The first time, it builds scene.blend: the object standing on a pale paper
backdrop, three area lights and a camera framed to its size, and Cycles.
The parts aren't copied in: each is linked from out/parts.blend, so the
scene shows them as they are now and keeps everything else. After that,
scene.blend belongs to the owner: make doesn't write it again, so parts
taken out of it stay out. A part design.py adds later appears in the
library, to link in (File, Link) or drag from the Asset Browser.

The scene carries reload_parts.py, which reloads the parts while Blender is
open whenever make rewrites them. Blender asks once to allow it (the
"Allow Execution" button).
"""

import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

RELOAD = '''"""Reloads the linked parts (out/parts.blend) when make rewrites them."""
import os

import bpy


def reload_parts():
    seen = bpy.app.driver_namespace.setdefault("reload_parts_seen", {})
    for library in bpy.data.libraries:
        path = bpy.path.abspath(library.filepath)
        try:
            when = os.path.getmtime(path)
        except OSError:
            continue
        if seen.setdefault(path, when) != when:
            seen[path] = when
            library.reload()
    return 1.0


old = bpy.app.driver_namespace.get("reload_parts")
if old and bpy.app.timers.is_registered(old):
    bpy.app.timers.unregister(old)
bpy.app.driver_namespace["reload_parts"] = reload_parts
bpy.app.timers.register(reload_parts, first_interval=1.0, persistent=True)
'''


def material(name, colour, roughness):
    m = bpy.data.materials.new(name)
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*colour, 1)
    bsdf.inputs["Roughness"].default_value = roughness
    return m


def sweep(scale, width=3.0, front=1.0, back=0.25, radius=0.3, height=1.5, steps=24):
    """Floor curving up into a wall behind: no horizon."""
    profile = [(-front, 0.0)]
    for i in range(steps + 1):
        a = math.pi / 2 * i / steps
        profile.append((back + radius * math.sin(a), radius * (1 - math.cos(a))))
    profile.append((back + radius, height))
    verts = [(x * scale, y * scale, z * scale) for x in (-width / 2, width / 2) for y, z in profile]
    n = len(profile)
    mesh = bpy.data.meshes.new("backdrop")
    mesh.from_pydata(verts, [], [(i, i + 1, n + i + 1, n + i) for i in range(n - 1)])
    return mesh


def link_part(name, library, parent):
    """An empty showing the library's collection of that name."""
    with bpy.data.libraries.load(str(library), link=True, relative=True) as (theirs, ours):
        ours.collections = [name]
    part = bpy.data.objects.new(name, None)
    part.instance_type = "COLLECTION"
    part.instance_collection = ours.collections[0]
    bpy.context.scene.collection.objects.link(part)
    part.parent = parent
    return part


def bounds(parts):
    corners = [o.matrix_world @ Vector(c) for p in parts for o in p.instance_collection.all_objects
               for c in o.bound_box]
    lo = Vector(tuple(min(c[i] for c in corners) for i in range(3)))
    hi = Vector(tuple(max(c[i] for c in corners) for i in range(3)))
    return lo, hi


def studio(scene_file, library):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    bpy.ops.wm.save_as_mainfile(filepath=str(scene_file))   # first, so links can be relative

    bpy.ops.object.empty_add()
    holder = bpy.context.object
    holder.name = "object"
    with bpy.data.libraries.load(str(library)) as (theirs, ours):
        names = list(theirs.collections)
    parts = [link_part(name, library, holder) for name in names]

    # Stood on the floor in the middle, the camera and lights scaled to it.
    bpy.context.view_layer.update()
    lo, hi = bounds(parts)
    holder.location = (-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z + 0.0005)
    size = max(hi - lo)
    scale = size / 0.12   # the lights below were set for a 12 cm object

    backdrop = bpy.data.objects.new("backdrop", sweep(scale))
    scene.collection.objects.link(backdrop)
    backdrop.data.materials.append(material("Backdrop", (0.85, 0.83, 0.79), 0.9))
    for face in backdrop.data.polygons:
        face.use_smooth = True

    bpy.ops.object.empty_add(location=(0, 0, (hi.z - lo.z) / 2))
    target = bpy.context.object
    target.name = "look at"

    direction = Vector((-0.4, -0.88, 0.32)).normalized()
    bpy.ops.object.camera_add(location=target.location + direction * size * 3.6)
    camera = bpy.context.object
    camera.data.lens = 85
    camera.constraints.new("TRACK_TO").target = target
    scene.camera = camera

    for name, where, power, area, colour in [("key", (-0.35, -0.30, 0.45), 9, 0.5, (1.0, 0.97, 0.92)),
                                             ("fill", (0.40, -0.25, 0.20), 2.5, 0.6, (0.92, 0.95, 1.0)),
                                             ("rim", (0.15, 0.20, 0.35), 6, 0.3, (1, 1, 1))]:
        bpy.ops.object.light_add(type="AREA", location=Vector(where) * scale)
        lamp = bpy.context.object
        lamp.name, lamp.data.energy, lamp.data.size, lamp.data.color = name, power * scale ** 2, area * scale, colour
        lamp.constraints.new("TRACK_TO").target = target

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.8, 0.8, 0.8, 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.15

    scene.unit_settings.length_unit = "MILLIMETERS"
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 256
    scene.cycles.use_denoising = True
    scene.cycles.device = "GPU"   # where there's one; the CPU otherwise
    scene.render.resolution_x, scene.render.resolution_y = 1600, 1600
    scene.view_settings.look = "AgX - Medium High Contrast"

    text = bpy.data.texts.new("reload_parts.py")
    text.from_string(RELOAD)
    text.use_module = True   # runs when the file opens, once allowed
    bpy.ops.wm.save_as_mainfile(filepath=str(scene_file))
    print(f"Made {scene_file.name}")


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    scene_file, library = Path(args[0]).resolve(), Path(args[1]).resolve()
    if scene_file.exists():
        print(f"{scene_file.name} is already there, and yours: left as it is")
        return
    try:
        studio(scene_file, library)
    except Exception:
        scene_file.unlink(missing_ok=True)   # saved early for its links: don't leave half a scene
        raise


main()
