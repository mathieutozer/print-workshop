"""blender_picture.py - A picture from the owner's scene, without opening Blender

Run by a project's make picture, inside Blender, on scene.blend:

    Blender -b --factory-startup scene.blend -P kit/blender_picture.py -- out/picture-front.png [view=back]

Renders the scene as it's set up, with the parts as they are now. view=back
turns the object round first, for this picture only: nothing is saved.
"""

import math
import sys
from pathlib import Path

import bpy


def gpu():
    """Blender run like this has no preferences of its own: use the GPU."""
    prefs = bpy.context.preferences.addons["cycles"].preferences
    for kind in ("METAL", "OPTIX", "CUDA", "HIP"):
        try:
            prefs.compute_device_type = kind
        except TypeError:
            continue
        prefs.get_devices()
        for device in prefs.devices:
            device.use = True
        return


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    picture = Path(args[0]).resolve()
    if "view=back" in args:
        bpy.data.objects["object"].rotation_euler.z += math.pi
    gpu()
    bpy.context.scene.render.filepath = str(picture)
    bpy.ops.render.render(write_still=True)
    print(f"Rendered {picture}")


main()
