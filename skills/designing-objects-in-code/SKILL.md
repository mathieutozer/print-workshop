---
name: designing-objects-in-code
description: Use when designing, changing or rendering a physical object as code (a 3D-printable part, case, enclosure, stand, holder, bracket, mount or lid) with build123d, CadQuery or similar, especially when it must fit a real product or start from a manufacturer's STL or STEP model, or needs pictures in Blender.
---

# Designing objects in code

## Overview

In code CAD the design is a program. You only see it if you deliberately look,
and its dimensions are only as true as their sources. So every number gets a
source, every change gets measured, and the whole object gets looked at, from
every side, after every change.

## Start with the kit

The kit beside this file has the environment, the runner, the checks and the
Blender scripts ready. Your job is one file, `design.py`. Don't set up Python,
write exporters or build a viewer.

```sh
sh ~/.claude/skills/designing-objects-in-code/kit/new.sh path/to/project     # design.py to fill in, a Makefile, checks/
cd path/to/project && make         # after every change to design.py
```

- `design.py`: the coordinate convention (origin, axes, units) in its docstring,
  parameters at the top with their sources, and `build()` returning
  `{name: part}`, each part where it sits in the whole object. Include reference
  parts that aren't printed (the product, its board, the tallest components) and
  name them in `REFERENCE`. `ON_BED` turns a part to print; `COLOURS` colours it.
- `make` writes `out/NAME.stl` (to print), `out/assembled/`, `out/design.step` and
  `out/look.png`, draws the parts in VS Code's OCP CAD Viewer if it's open, and
  prints each part's size and volume. It reports a part whose mesh has holes,
  and any two parts that overlap, as `PROBLEM:` lines.
- `make openings` lists every opening. `make blend` opens a Blender scene that
  follows each `make`, and `make picture` (with `VIEW=back` for the back) renders it.
- build123d API: read `build123d.md` here before writing code. It's tested, and
  common guesses (`build123d.draw`, `.offset(Z=...)`, `Torus(thickness=...)`)
  don't exist.

## Work in the open

The owner watches the design take shape, so everything you make goes in the
project folder, where they can see it. Nothing goes in /tmp or a scratch folder.

- Checks are scripts in the project (`checks/`, named for what they check, such
  as `checks/lid_fits.py`), so the owner can read and rerun them. Keep them
  rather than deleting them when they pass.
- Pictures go in `out/`, named for what they show (`out/look-back.png`,
  `out/section-lid.png`), and are overwritten on each pass, so the owner can
  keep them open.
- Every pass ends with the design script run, so the STLs in `out/` are always
  the current design. If a live viewer or a Blender scene linked to the parts is
  open (below), it then shows the change too.
- Before each pass, say in a line what you're about to change or check.

## Where the numbers come from

| Thing | Source |
|---|---|
| A product | The maker's dimension drawings (PDF), datasheets, their STEP or STL |
| A standard thing (cards, coins, screws) | The published standard: look it up |
| Anything else | Ask the owner to measure it with calipers |

Put each number's source in a comment beside it. If you must assume one, say so
in your report as an assumption. Photos and rulers are a last resort.

To start from a maker's model, prefer STEP. For an STL, use `trimesh` `split()`,
identify bodies by bounding-box size, and turn each into a solid with
`Mesher().read`. Booleans on those work. A maker's STL often holds two copies of
the parts (assembled, and laid out to print): pick the assembled set.

## Before changing a feature that's already there

**Find out what it's for before you close or move it.** Holes in a case are
usually clearance for a component, screw access, a way to open it, a vent, a
strap point or an antenna window.

- Get its purpose from the drawings, then check its depth against the reference
  parts. Plugging a clearance hole flush puts plastic where a component sits. To
  hide one, cover it from outside instead (a raised plate, a thicker wall), or
  ask.
- If it's the way the thing opens (a pry notch, a nail pocket), keep a way to
  open it. Don't remove the last one.
- A feature often spans mating parts: a notch in the frame and a scoop in the
  lid behind it. Check every part around it.

## Measure every change

| Check | How |
|---|---|
| Printable mesh | `mesh.merge_vertices(digits_vertex=4)`, then `mesh.is_watertight` on each STL |
| Mating parts don't collide | `(a & b)` is `None` or has volume ≈ 0, against the reference parts too |
| A fill or cut did only what you meant | Volume added or removed ≈ what you expected |
| A cavity stays sealed inside | `(part & cavity).volume == cavity.volume` |
| Every opening, listed | `make openings`, or `kit/openings.py part.stl [--axis y] [--outline]`. It sweeps at 0.2 mm: sparse slices miss things |
| Gaps and fits at a joint | Sections across the joint, read as numbers |

## Look at it

Render the assembled object from the front, back, sides and an angle, and crop in
on whatever changed. Then look at the pictures: numbers don't catch a mirrored
label, a cutout on the wrong face, or an ugly result.

- Quick look: `out/look.png`, which every `make` redraws. Open it and look at it.
- Real picture: `make picture`. Blender run like this opens no window, so it works
  even where GUIs aren't allowed. When the quick look is too crude to judge,
  render rather than settling for sections.
- Two layouts are kept for you: assembled (`build()`, pictures, checks) and on
  the bed (`ON_BED`, the STLs).

## Printing it (FDM, 0.4 mm nozzle)

| Topic | Rule |
|---|---|
| Bed face | Choose one per part. Anything standing proud of the bed face hangs in the air: make it a separate part, glued into a pocket one layer deep |
| Supports | None needed for overhangs up to 45°, or for short bridges |
| Walls and skins | At least 2 perimeters (0.8 mm) and 2 layers |
| Text | Bold, 4 mm or bigger, pressed in one layer deep. Mirror text that faces down: `mirror(Text(...), about=Plane.YZ)` |
| Fits | 0.15–0.25 mm per side. Snaps and press fits need a test print, so suggest one |
| Magnets and inserts | Seal them in a cavity with a layer of plastic above and below, and pause the print at the cavity's top. Print that height for the owner |

## Booleans that fail

- **Flush faces leave open edges** where solids made from meshes meet. Overlap the
  new solid 0.05 mm into its neighbour, or stop it 0.05 mm short.
- **Filling a notch in a wall:** intersect a block with the object's outline, or
  extrude the cross-section from beside the notch, so the outside stays flush.

## Blender

- **Run it from a script:**
  `Blender -b --factory-startup -P script.py -- args`. `--factory-startup` keeps
  the user's add-ons out of it. Import with
  `wm.stl_import(filepath=..., global_scale=0.001)`, so the scene is in metres,
  which is what its lights expect.
- **The kit does this already:** `make parts`, `make blend`, `make picture`. The
  rest of this section is for when you build your own.
- **For repeated renders, keep the parts and the scene apart.** A parts library
  (`parts.blend`: one collection per part, `collection.asset_mark()`) is
  rewritten on every build. The owner's `scene.blend` links those collections as
  instances (`bpy.data.libraries.load(path, link=True, relative=True)`, then an
  empty with `instance_type="COLLECTION"`), and the build never writes it.
  `library.reload()` updates an open scene. Put a timer in a text block with
  `use_module=True` and it runs whenever the library file changes.
- Render a picture with `-b scene.blend -P render.py`, changing the pose in
  memory and never saving.

## Common mistakes

| Mistake | Instead |
|---|---|
| Plugging holes you don't understand | Find their purpose. Cover from outside, or ask |
| Removing the only way to open it | Keep or replace the pry point |
| Guessing a real object's size | Look it up, or ask for a measurement, and label assumptions |
| Writing your own voxeliser or rasteriser to find holes | Use `openings.py`, or trimesh sections |
| Checking only the part you changed | Check the mating parts and the reference contents |
| Reporting from numbers alone | Render it, look at it, then report |
| Overwriting the owner's Blender scene on each build | Use a parts library plus a scene that links it |
| Checks and pictures in /tmp, where the owner can't follow | Put them in `checks/` and `out/` in the project |
| Setting up Python, exporters or a viewer by hand | `new.sh`, then `make` |
| Writing build123d from memory | Check `build123d.md`, then run `make` after every few lines |
