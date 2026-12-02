"""openings.py - Find every opening in a printed part, by measurement

Sweeps a cutting plane through each STL and reports every enclosed hole it
finds in the cross-sections (a slot in a wall, a hole in a floor, a pocket
seen side-on), merged into boxes across the planes that cut it.

    python openings.py part.stl [more.stl ...] [--axis x|y|z] [--step 0.2]

With no --axis it sweeps all three. Each hole is listed as its extent along
the swept axis and its box in the other two, in the STL's own units, and
whether it reaches the part's outside along that axis: "through" (both
sides), "open at the low/high side" (a pocket, such as a nail pocket), or
"inside" (a sealed void, or a hole in a wall away from the part's ends:
check those with a sweep across that wall). A hole
in a wall shows up when the sweep runs across that wall (a hole in a y-facing
wall: --axis y). Needs trimesh, numpy and matplotlib; not shapely or rtree.

A notch at an edge isn't enclosed, so it isn't a hole here: compare the
part's outline between planes with --outline to see notches and steps.
"""

import argparse

import numpy as np
import trimesh
from matplotlib.path import Path

AXES = "xyz"


def loops_at(mesh, axis, value):
    """The closed loops where the plane cuts the mesh, in the plane's two
    other coordinates."""
    normal = np.zeros(3)
    normal[AXES.index(axis)] = 1
    origin = normal * value
    section = mesh.section(plane_origin=origin, plane_normal=normal)
    if section is None:
        return []
    keep = [i for i in range(3) if AXES[i] != axis]
    return [loop[:, keep] for loop in section.discrete if len(loop) > 2]


def holes(loops):
    """Loops inside an odd number of others are holes in the material."""
    paths = [Path(loop) for loop in loops]
    found = []
    for i, loop in enumerate(loops):
        point = loop[0]
        depth = sum(1 for j, path in enumerate(paths) if j != i and path.contains_point(point))
        if depth % 2 == 1:
            found.append(np.r_[loop.min(0), loop.max(0)])
    return found


def sweep(mesh, axis, step):
    lo, hi = mesh.bounds[:, AXES.index(axis)]
    groups = []   # [first, last, box]
    for value in np.arange(lo + step / 2, hi, step):
        for box in holes(loops_at(mesh, axis, value)):
            for group in groups:
                near = group[1] >= value - step * 1.5
                overlap = not (box[2] < group[2][0] or box[0] > group[2][2] or
                               box[3] < group[2][1] or box[1] > group[2][3])
                if near and overlap:
                    group[1] = value
                    group[2] = np.r_[np.minimum(group[2][:2], box[:2]), np.maximum(group[2][2:], box[2:])]
                    break
            else:
                groups.append([value, value, box])
    return groups


def outline(mesh, axis, step):
    """The part's extent in the other two axes, plane by plane."""
    lo, hi = mesh.bounds[:, AXES.index(axis)]
    for value in np.arange(lo + step / 2, hi, step):
        loops = loops_at(mesh, axis, value)
        if loops:
            points = np.vstack(loops)
            print(f"  {axis}={value:7.2f}  {points.min(0).round(2)} .. {points.max(0).round(2)}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("stl", nargs="+")
    parser.add_argument("--axis", choices=list(AXES))
    parser.add_argument("--step", type=float, default=0.2)
    parser.add_argument("--outline", action="store_true")
    args = parser.parse_args()
    for name in args.stl:
        mesh = trimesh.load(name, force="mesh")
        print(f"{name}: bounds {mesh.bounds[0].round(2)} .. {mesh.bounds[1].round(2)}, "
              f"watertight {mesh.is_watertight}")
        for axis in [args.axis] if args.axis else AXES:
            if args.outline:
                outline(mesh, axis, args.step)
                continue
            other = [a for a in AXES if a != axis]
            lo, hi = mesh.bounds[:, AXES.index(axis)]
            for first, last, box in sweep(mesh, axis, args.step):
                low, high = first <= lo + args.step, last >= hi - args.step
                reach = {(True, True): "through", (True, False): "open at the low side",
                         (False, True): "open at the high side", (False, False): "inside"}[low, high]
                print(f"  hole across {axis} {first:.2f}..{last:.2f}: "
                      f"{other[0]} {box[0]:.2f}..{box[2]:.2f}, {other[1]} {box[1]:.2f}..{box[3]:.2f}  ({reach})")


if __name__ == "__main__":
    main()
