"""look.py - A quick picture of the whole object from four sides

    kit/.venv/bin/python kit/look.py out/assembled out/look.png

run.py draws one each time (out/look.png). Good for a glance; for a real
picture, use Blender (make picture).
"""

import sys
from pathlib import Path

import matplotlib
import numpy as np
import trimesh

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from mpl_toolkits.mplot3d.art3d import Poly3DCollection

VIEWS = [("Front", 15, -90), ("Back", 15, 90), ("Above, at an angle", 35, -55), ("Below, at an angle", -35, 125)]
LIGHT = np.array([0.3, -0.5, 0.8])


def draw(folder, picture, colours=None):
    colours = colours or {}
    meshes = {f.stem: trimesh.load(f) for f in sorted(Path(folder).glob("*.stl"))}
    if not meshes:
        return
    lo = np.min([m.bounds[0] for m in meshes.values()], axis=0)
    hi = np.max([m.bounds[1] for m in meshes.values()], axis=0)
    middle, reach = (lo + hi) / 2, (hi - lo).max() / 2

    fig = plt.figure(figsize=(12, 12))
    for i, (title, elev, azim) in enumerate(VIEWS):
        ax = fig.add_subplot(2, 2, i + 1, projection="3d")
        for name, mesh in meshes.items():
            colour = np.array(matplotlib.colors.to_rgb(colours.get(name, "#d8d2c4")))
            light = LIGHT if elev > 0 else LIGHT * [1, 1, -1]
            shade = 0.35 + 0.65 * np.clip(mesh.face_normals @ (light / np.linalg.norm(light)), 0, 1)
            ax.add_collection3d(Poly3DCollection(mesh.triangles, facecolors=colour * shade[:, None], linewidths=0))
        for axis, centre in zip("xyz", middle):
            getattr(ax, f"set_{axis}lim")(centre - reach, centre + reach)
        ax.set_box_aspect((1, 1, 1))
        ax.view_init(elev, azim)
        ax.set_title(title)
        ax.set_axis_off()
    plt.tight_layout()
    plt.savefig(picture, dpi=90)
    plt.close(fig)


if __name__ == "__main__":
    draw(sys.argv[1], sys.argv[2])
