# Print Workshop

Design 3D-printable objects in code with Claude, and print them on a Bambu Lab
P2S (with an AMS 2 Pro) from a Mac app.

- **`skills/designing-objects-in-code/`**: a Claude Code skill and its kit. Every
  object is a project folder with a `design.py` (build123d) and a `Makefile`;
  `make` writes the STLs, pictures and checks.
- **`Spools/`**: a macOS app. It tracks your filament spools and which AMS slot
  each is in, watches the printer (status, camera, timelapses), and its
  **Workshop** window shows your projects, their parts and sliced plates, and
  prints them. It also serves MCP so Claude can drive it. `Spools/AGENTS.md`
  documents its files and tools in full.
- **`Spools/slice.py`, `send.py`, `bambu.py`**: slicing with Bambu Studio's own
  profiles, and sending a job to the printer, from the command line.

## Set it up by asking Claude

In Claude Code, say:

> Clone https://github.com/mathieutozer/print-workshop to ~/code/print-workshop and set it up by following its SETUP.md.

Claude installs the tools, the skill and the app, and asks you for the printer's
IP address, serial number and access code.

## Download the app

Get `Spools.zip` from the [latest release](https://github.com/mathieutozer/print-workshop/releases/latest), unzip it and
drag Spools to Applications. It is signed and notarized, so it opens normally.
Then follow steps 1, 2 and 4 below (you can skip building it in Xcode).

## Setup

Needs macOS 26 or later, [uv](https://docs.astral.sh/uv/) (`brew install uv`),
[Bambu Studio](https://bambulab.com/en/download/studio) in /Applications, and
optionally Blender for nicer pictures. Xcode only if you build the app yourself.

1. `./install.sh` links the skill into `~/.claude/skills` and sets up its Python.
2. Tell the apps where the printer is. Put its LAN details in
   `~/.kiln/config.yaml` (they're on the printer's screen under
   Settings → LAN only / network; keep this file to yourself):

   ```yaml
   active_printer: p2s
   printers:
     p2s:
       host: 192.168.x.x
       serial: YOUR_SERIAL
       access_code: "12345678"
   ```

3. Or build it yourself: open `Spools/Spools.xcodeproj` in Xcode, pick your own team under Signing &
   Capabilities (and change the bundle id if Xcode asks), and run it.
4. Optional, so Claude can see and drive Workshop while it runs:
   `claude mcp add --transport http --scope user workshop http://127.0.0.1:7350/mcp`

## Making something

Ask Claude for the object ("design a hook for my bike helmet, 25 mm rail").
The skill starts a project with `kit/new.sh`, or use **New Project** in
Workshop, which also adds the print targets and a `print.json` recipe. New
projects go in `~/code/3D` unless you choose another folder; Workshop's list of
projects is `~/.kiln/workshop.json`.

In Workshop, pick a part, pick its spool, and press Print: the app slices it,
checks the slot has that filament and enough of it, and asks before it starts.
Nothing cancels a print except you.

## Making a release

`TEAM_ID=… NOTARY_PROFILE=… scripts/release.sh` builds, signs with your
Developer ID, notarizes and staples the app into `build/Spools.zip`; attach
that to a GitHub release.
