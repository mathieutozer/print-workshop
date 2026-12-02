"""blender_parts.py - The parts, as a library for Blender scenes to link

Run by a project's make parts, inside Blender:

    Blender -b --factory-startup -P kit/blender_parts.py -- out/assembled out/parts.blend out/design.json

Brings in each assembled part (run.py writes them), gives it a plastic in
its COLOURS colour, and puts it in a collection of its own name, marked as
an asset. scene.blend (blender_scene.py) links these collections, so it
picks up new parts each time this file is rewritten, and keeps its own
lights, camera and render settings. Millimetres in, metres in Blender.
"""

import json
import math
import sys
from pathlib import Path

import bpy

MM = 0.001


def srgb(hex_colour):
    h = hex_colour.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def linear(c):
    return tuple(v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in c)


def plastic(name, hex_colour):
    m = bpy.data.materials.new(name)
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*linear(srgb(hex_colour)), 1)
    bsdf.inputs["Roughness"].default_value = 0.45
    return m


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    folder, library, info = Path(args[0]), Path(args[1]).resolve(), json.loads(Path(args[2]).read_text())
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for stl in sorted(folder.glob("*.stl")):
        bpy.ops.wm.stl_import(filepath=str(stl), global_scale=MM)
        part = bpy.context.selected_objects[0]
        part.name = part.data.name = stl.stem
        part.data.materials.append(plastic(stl.stem, info["colours"].get(stl.stem, "#d8d2c4")))
        bpy.context.view_layer.objects.active = part
        bpy.ops.object.shade_smooth_by_angle(angle=math.radians(30))   # flat faces stay flat
        collection = bpy.data.collections.new(stl.stem)
        bpy.context.scene.collection.children.link(collection)
        bpy.context.scene.collection.objects.unlink(part)
        collection.objects.link(part)
        collection.asset_mark()
    bpy.ops.wm.save_as_mainfile(filepath=str(library), compress=True)
    print(f"Saved {library}")


main()
