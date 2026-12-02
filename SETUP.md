# Setting up Print Workshop (for Claude)

You're setting this up on the person's Mac so they can design objects with you
and print them on a Bambu Lab P2S with an AMS 2 Pro. Work through the steps in
order, tell them in a line what each one does before you do it, and ask before
installing anything. Skip a step that's already done.

## 1. Check the Mac

- `sw_vers -productVersion` must be 27 or later (the Spools app needs it).
- Homebrew: `brew --version`. If it's missing, show them the one-line installer
  from https://brew.sh and let them run it (it asks for their password).

## 2. Keep the repo where it is

This repo should live somewhere permanent, such as `~/code/print-workshop`
(clone it there if you haven't). The skill is linked from here, and the Spools
app finds `Spools/slice.py` here, so don't move or delete it afterwards.

## 3. Install the tools

```sh
brew install uv                     # the design kit's Python
brew install --cask bambu-studio    # slicing uses its printer profiles
brew install --cask blender         # optional: nicer pictures of designs
```

Bambu Studio must end up at `/Applications/BambuStudio.app`. Open it once so
macOS clears it to run, then quit it.

## 4. Install the skill

```sh
./install.sh
```

It links `skills/designing-objects-in-code` into `~/.claude/skills` and builds
the kit's Python (a few minutes the first time). Tell them to restart Claude
Code afterwards so the skill loads.

## 5. Install the Spools app

```sh
curl -fL -o /tmp/Spools.zip https://github.com/mathieutozer/print-workshop/releases/latest/download/Spools.zip
ditto -x -k /tmp/Spools.zip /Applications && rm /tmp/Spools.zip
```

It's signed and notarized, so it opens normally.

## 6. Tell it where the printer is

Ask the person for the printer's **IP address**, **serial number** and **access
code**. The printer's owner can give them, or they're on the printer's screen
(Settings → Network / LAN). The Mac must be on the same network as the printer.

Write them to `~/.kiln/config.yaml` exactly in this shape, then
`chmod 600 ~/.kiln/config.yaml`. Never print the access code back in chat or
in a command's output.

```yaml
printers:
  p2s:
    type: bambu
    host: 192.168.1.50
    access_code: "12345678"
    serial: 01P00A000000000
    printer_model: bambu_p2s
active_printer: p2s
```

Check the printer answers: `nc -z -G 3 <host> 8883 && echo reachable`.

## 7. First launch

Open Spools (`open -a Spools`). Its printer window should show the printer
connected and what the AMS sees in each slot. If it says no printer is saved,
step 6's file is wrong; if it can't connect, check the IP and that the Mac is
on the printer's network.

## 8. Record the spools

Printing picks the AMS slot whose spool matches the part, so the app needs to
know what's loaded. Ask the person what's in slots A1–A4 and the external
holder (the printer's own report, shown in the app, helps), and write
`~/.kiln/spools.json` as `Spools/AGENTS.md` describes. They can also add
spools in the app.

## 9. Let Claude drive the app (optional)

```sh
claude mcp add --transport http --scope user workshop http://127.0.0.1:7350/mcp
```

While Spools is open, this lets you see the 3D view, rebuild, and line up a
print; the person always presses Print themselves.

## 10. Try it

Suggest a small first object ("a 40 mm test cube with my name on it"). Use the
designing-objects-in-code skill: make the project with Workshop's New Project
or `new.sh` in `~/code/3D`, design it, `make print`, and let them print it from
Workshop.
