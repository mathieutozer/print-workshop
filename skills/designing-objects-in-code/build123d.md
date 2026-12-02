# build123d, the parts that get guessed wrong

Every line here runs on build123d 0.13 (the kit's). There is no
`build123d.draw`, no `.offset(Z=...)` on a solid, and no `Torus(thickness=...)`:
moving is `Pos(...) *`, turning is `Rot(...) *`.

```python
from build123d import *

MIN = (Align.CENTER, Align.CENTER, Align.MIN)          # centred, sitting on z = 0

box = Box(40, 30, 10, align=MIN)
can = Cylinder(radius=20, height=50, align=MIN)
moved = Pos(10, 0, 5) * Rot(0, 0, 45) * Box(5, 5, 5)    # turn, then move
ring = Pos(25, 0, 25) * Rot(90, 0, 0) * Torus(major_radius=12, minor_radius=3)   # standing upright

joined = can + ring                                     # union
drilled = box - Pos(0, 0, -1) * Cylinder(3, 20, align=MIN)   # cut right through: overshoot
common = box & can                                      # intersection; empty has volume 0

shell = offset(can, amount=-2, openings=can.faces().sort_by(Axis.Z)[-1])   # hollow, open top
plate = extrude(RectangleRounded(40, 20, 3), amount=2)  # a 2D shape, pulled up from z = 0
plate = fillet(plate.edges().group_by(Axis.Z)[-1], radius=0.8)    # round the top edges
plate = chamfer(plate.edges().group_by(Axis.Z)[0], length=0.4)    # chamfer the bottom edges

profile = Polyline((0, 0), (20, 0), (20, 5), (5, 30), (0, 30), close=True)
vase = revolve(make_face(Plane.XZ * profile), axis=Axis.Z)   # a profile spun round z
funnel = loft([Circle(10), Pos(0, 0, 20) * Circle(5)])

words = extrude(Text("Hi", font_size=6, font_style=FontStyle.BOLD), amount=0.4)
backwards = mirror(words, about=Plane.YZ)               # for a face read from below
```

- **Picking edges and faces:** `part.edges()` and `part.faces()`, then
  `.group_by(Axis.Z)[-1]` (the highest), `[0]` (the lowest), or
  `.sort_by(Axis.X)`. A fillet's radius must be less than half the wall it
  rounds, or it fails.
- **Measuring:** `part.volume`, `part.bounding_box().size` (`.X`, `.Y`, `.Z`),
  `.min` and `.max`, `part.is_valid`.
- **Cuts that just touch a face** leave a skin. Make every cutter overshoot by
  0.1 mm or more.
