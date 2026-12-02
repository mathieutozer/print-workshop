# An object designed in code. Write design.py, then make; the kit does the rest.
# Made by kit/new.sh; the kit is designing-objects-in-code/kit.

KIT ?= @KIT@
PY = $(KIT)/.venv/bin/python
BLENDER_APP ?= /Applications/Blender.app
BLENDER = $(BLENDER_APP)/Contents/MacOS/Blender

# out/: STLs to print, out/assembled/, design.step, look.png; and the viewer.
design: $(PY)
	$(PY) $(KIT)/run.py design.py

# Every opening in the printed parts.
openings: design
	$(PY) $(KIT)/openings.py out/*.stl

# out/parts.blend, the parts for Blender. An open scene.blend reloads them.
parts: design
	@if [ -x "$(BLENDER)" ]; then \
		"$(BLENDER)" -b --factory-startup -P $(KIT)/blender_parts.py -- out/assembled out/parts.blend out/design.json \
			| grep -E "^Saved|rror"; \
	else echo "No Blender at $(BLENDER_APP): skipping out/parts.blend"; fi

# scene.blend: made the first time, the owner's after that.
scene.blend:
	$(MAKE) parts
	"$(BLENDER)" -b --factory-startup -P $(KIT)/blender_scene.py -- scene.blend out/parts.blend | grep -E "Made|left|rror"

blend: parts scene.blend
	open -a "$(BLENDER_APP)" scene.blend

# out/picture-front.png from scene.blend, or VIEW=back.
VIEW ?= front
picture: parts scene.blend
	"$(BLENDER)" -b --factory-startup scene.blend -P $(KIT)/blender_picture.py -- out/picture-$(VIEW).png view=$(VIEW) \
		| grep -E "Rendered|rror"

$(PY):
	sh $(KIT)/setup.sh

.PHONY: design openings parts blend picture
