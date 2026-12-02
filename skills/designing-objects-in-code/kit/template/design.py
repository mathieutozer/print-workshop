"""design.py - WHAT THIS IS, in a line

Millimetres. The origin and axes: SAY WHERE, e.g. "the middle of the base
at x = y = 0, the base on z = 0, the front facing -y".

Write build(); run make. The kit (run.py) writes the print files and
pictures to out/ and shows the parts in VS Code's OCP CAD Viewer.
"""

from build123d import *

# Every number with where it came from: a drawing, a standard, a caliper
# measurement, or "assumed" (and say so in the report).
WIDTH = 60.0       # assumed
DEPTH = 40.0       # assumed
HEIGHT = 20.0      # assumed
WALL = 2.0         # 5 perimeters of a 0.4 mm nozzle
FLOOR = 1.6        # 8 layers of 0.2 mm
CORNER = 4.0       # assumed

MIN = (Align.CENTER, Align.CENTER, Align.MIN)   # centred, sitting on z = 0

# Optional: parts there to fit around and check against, not printed.
REFERENCE = set()
# Optional: colours for the viewer, out/look.png and Blender.
COLOURS = {"tray": "#d8d2c4"}
# Optional: how a part turns to print (it's then set down on z = 0).
ON_BED = {}


def build():
    """Every part, where it sits in the whole object."""
    outside = extrude(RectangleRounded(WIDTH, DEPTH, CORNER), HEIGHT)
    inside = Pos(0, 0, FLOOR) * extrude(RectangleRounded(WIDTH - 2 * WALL, DEPTH - 2 * WALL, CORNER - WALL), HEIGHT)
    tray = outside - inside
    tray = fillet(tray.edges().group_by(Axis.Z)[-1], WALL / 2 - 0.01)   # round the rim
    return {"tray": tray}
