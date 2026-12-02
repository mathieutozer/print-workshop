"""run.py - Build a design.py: print files, checks, pictures and the viewer

Run by a project's make (kit/new.sh made it):

    kit/.venv/bin/python kit/run.py design.py

design.py's build() returns {name: part}. For each part this writes, into
out/ beside design.py:

- out/NAME.stl, to print: the part on the bed (ON_BED turns it, then it's
  set down on z = 0), its mesh joined up and checked for holes.
- out/assembled/NAME.stl: where it sits in the whole object, for pictures
  and for Blender (kit/blender_parts.py).
- out/design.step: the printed parts, assembled, for other CAD programs.
- out/look.png: the whole object from four sides.

It also draws the parts in VS Code's OCP CAD Viewer, if one is open, and
checks that no two parts overlap. It prints each part's size and volume,
then the problems it found, and exits 1 if there were any.

design.py may also set:
- REFERENCE = {"name", ...}: parts there to fit things around, not printed.
- COLOURS = {"name": "#rrggbb"}: for the viewer, look.png and Blender.
- ON_BED = {"name": Rot(180, 0, 0)}: how each part turns to print.
"""

import importlib.util
import json
import sys
from pathlib import Path

import trimesh
from build123d import Compound, Pos, export_step, export_stl

import look

DEFAULT_COLOUR = "#d8d2c4"


def load(path):
    spec = importlib.util.spec_from_file_location("design", path)
    design = importlib.util.module_from_spec(spec)
    sys.path.insert(0, str(path.parent))
    spec.loader.exec_module(design)
    return design


def write_stl(part, path):
    """The STL, its corners joined; whether it's watertight."""
    export_stl(part, path)
    mesh = trimesh.load(path)
    mesh.merge_vertices(digits_vertex=4)
    mesh.export(path)
    return mesh.is_watertight


def on_bed(part, turn):
    turned = turn * part
    return Pos(0, 0, -turned.bounding_box().min.Z) * turned


def main():
    design_file = Path(sys.argv[1]).resolve()
    out = design_file.parent / "out"
    (out / "assembled").mkdir(parents=True, exist_ok=True)

    design = load(design_file)
    parts = design.build()
    reference = set(getattr(design, "REFERENCE", ()))
    colours = {name: getattr(design, "COLOURS", {}).get(name, DEFAULT_COLOUR) for name in parts}
    turns = getattr(design, "ON_BED", {})
    problems = []

    for old in list(out.glob("*.stl")) + list((out / "assembled").glob("*.stl")):
        if old.stem not in parts:
            old.unlink()   # a part design.py no longer makes

    for name, part in parts.items():
        size = part.bounding_box().size
        note = "  (reference, not printed)" if name in reference else ""
        print(f"{name:14s} {size.X:7.2f} x {size.Y:7.2f} x {size.Z:7.2f} mm  {part.volume / 1000:8.2f} cm3{note}")
        write_stl(part, out / "assembled" / f"{name}.stl")
        if name in reference:
            continue
        printed = on_bed(part, turns[name]) if name in turns else part
        if not write_stl(printed, out / f"{name}.stl"):
            problems.append(f"{name}.stl has holes in its mesh: a slicer may not print it")

    names = list(parts)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            common = parts[a] & parts[b]
            if common is not None and common.volume > 0.01:
                problems.append(f"{a} and {b} overlap by {common.volume:.2f} mm3")

    printed = [part for name, part in parts.items() if name not in reference]
    if printed:
        export_step(Compound(printed), out / "design.step")
    (out / "design.json").write_text(json.dumps({"colours": colours, "reference": sorted(reference)}, indent=1))
    look.draw(out / "assembled", out / "look.png", colours)

    from ocp_vscode import Camera, get_port, show
    if get_port():
        show(*parts.values(), names=names, colors=[colours[n] for n in names], reset_camera=Camera.KEEP)

    print(f"Wrote {len(printed)} parts to print, and out/look.png")
    for problem in problems:
        print(f"PROBLEM: {problem}")
    if not problems:
        print("No problems found")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
