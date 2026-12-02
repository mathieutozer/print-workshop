# Spools: the spool file

The Spools app keeps the spools you own and which slot of the printer
(a Bambu Lab P2S with an AMS 2 Pro) each is in, in one JSON file:

```
~/.kiln/spools.json
```

(`SPOOLS_FILE` in the environment points the app at another file.) Anything
may read or write it: the app watches the file and shows a change within a
moment, and each change made in the app starts from what's on disk, so it
keeps yours.

## Writing it

- Write the whole file and replace it in one go: write a temporary file
  beside it, then rename it over `spools.json`. The app ignores a file it
  can't read, and while the file doesn't read it refuses to make changes,
  so it never writes over half of yours.
- Keep the fields of spools you don't mean to change. A field left out
  takes its default (below), so a new spool needs only what you know; the
  app writes every field back, sorted and pretty-printed, when it next
  saves. The order of keys doesn't matter; keys it doesn't know are dropped.
- Don't invent slots: there are five (below). A spool is in at most one.
- A spool with `externalOnly: true` belongs only in `EXT`.

## The format

```json
{
  "version": 1,
  "spools": [
    {
      "id": "29C9D90E-37BB-4B96-B381-DB3B6B963310",
      "material": "PLA",
      "filament": "PLA Basic",
      "brand": "Bambu Lab",
      "colorName": "Platinum",
      "colorHex": "D9D6CF",
      "profile": "Bambu PLA Basic @BBL P2S",
      "weightGrams": 1000,
      "remaining": 0.82,
      "nozzleMin": 190,
      "nozzleMax": 230,
      "externalOnly": false,
      "notes": ""
    }
  ],
  "slots": {
    "A1": "29C9D90E-37BB-4B96-B381-DB3B6B963310"
  },
  "jobFolders": ["~/code/3D/shelf-bracket/out/print"]
}
```

### `spools`: every spool you have, loaded or on the shelf

| Field | Type | Default | What it is |
|---|---|---|---|
| `id` | string, a UUID | a new one | The spool's identity, used in `slots`. Make one for a new spool (`uuidgen`); either case reads. |
| `material` | string | `PLA` | The family the printer and slicer go by: `PLA`, `PETG`, `ABS`, `ASA`, `TPU`, `PA`, `PC`. It's matched against what the printer reads by family, so `PETG` matches the printer's `PETG-HF`. |
| `filament` | string | `material` | The product: `PLA Basic`, `PETG HF`, `PLA Silk+`. |
| `brand` | string | empty | `Bambu Lab`, `eSun`, `Polymaker`. May be empty. |
| `colorName` | string | empty | What you call the colour: `Platinum`. |
| `colorHex` | string | `F2F2F2` | `RRGGBB`; a `#` or lowercase is read too. Compared with the printer's reading and with what jobs ask for loosely, so close is close enough. |
| `profile` | string | empty | The slicer's filament profile for this spool, by its name in Bambu Studio: `Bambu PLA Basic @BBL P2S`. May be empty. |
| `weightGrams` | integer | `1000` | The spool's filament when full: `1000`, `250`. |
| `remaining` | number, 0 to 1 | `1` | How much is left. |
| `nozzleMin`, `nozzleMax` | integer | `190`, `230` | The nozzle temperatures it prints at, °C. |
| `externalOnly` | boolean | `false` | It can't feed through the AMS (TPU 95A, cardboard spools): only `EXT`. |
| `notes` | string | empty | Anything: where it's kept, when it was dried. |

### `slots`: which spool is in which slot

A map from the slot's name to the `id` of the spool in it. A slot with
nothing in it is left out: a `null` there makes the whole file unreadable.
Every `id` here should be a spool in `spools`; one that isn't shows as an
empty slot. The names:

| Name | The printer's tray id | Where |
|---|---|---|
| `A1` | 0 | AMS 2 Pro, unit A, slot 1 |
| `A2` | 1 | slot 2 |
| `A3` | 2 | slot 3 |
| `A4` | 3 | slot 4 |
| `EXT` | 254 | the external spool holder |

The tray id is what `kiln print --ams-mapping` and `kiln ams` call the slot.
A spool not in `slots` is on the shelf.

`version` is 1. `spools`, `slots` and `jobFolders` may each be left out
(empty).

### `jobFolders`

Folders searched, with their subfolders, for sliced jobs (`*.gcode.3mf`), to
show which slot each would print from. `~` is your home folder.

## Who else writes it

- `send.py` (`make send` in `case/` and other projects): once the printer
  has started a job, it takes the job's grams off the `remaining` of the
  spool it printed from.
- The app: for a Bambu spool with a tag, whose record matches what the
  printer reads, it copies the printer's own estimate of what's left into
  `remaining` each time it reads the printer.

## What the printer says

The app compares each slot with the printer's own report, which it gets
over one LAN connection kept open to the printer (MQTT, as Bambu Studio
does): what the AMS sees in each slot (a spool or not, and for a Bambu
spool with its tag, or one set on the printer's screen, its material and
colour), and what's set for the external holder. That isn't in this file
and isn't written by the app; nothing here is sent to the printer.

## The log of jobs

`prints.jsonl`, beside the spool file: one JSON object a line. `send.py`
writes one when a job starts (`name`, `file`, `slot`, `spool`, `grams`,
`started` in Unix seconds), and the app another, with the same `name` and
`started`, when it sees the job end (`ended`, `result`: `finished` or
`failed`). Append to it; don't rewrite it.

## The printer

Its address, serial and access code are read from `~/.kiln/config.yaml`
(where `kiln auth` saved them; Kiln itself isn't needed): `printers:` →
the `active_printer`'s `host`, `serial` and `access_code`. Never print the
access code.

## Timelapses

While a job prints (the printer says RUNNING, not while it heats, levels or
is paused), the app keeps every frame of the chamber camera, about two a
second, and when the job ends makes a movie of them about a minute long:

```
~/Movies/Spools Timelapses/2026-11-07 08.47 bracket_left/
    frames/000001.jpg …     every frame, numbered without gaps, until the movie
    timelapse.json          {"name", "started", "ended", "result", "frames"}
    bracket_left.mp4             the movie, once the job has ended
```

`started` is the job's `started` in `prints.jsonl`, which is how the app
finds a job's timelapse (and carries on in the same folder if it opens again
mid-print). Once the movie is made, the frames are deleted to save space
(about 470 MB an hour) and their count written in `frames`; a folder whose
movie failed keeps them, and gets its movie when the app next sees the
printer free. `SPOOLS_TIMELAPSES` in the
environment points the app at another folder.

## Workshop: the projects

The app's window is Workshop: projects, their parts and sliced plates, the
spools and the printer in one place. Its list of project folders is

```
~/.kiln/workshop.json
```

```json
{ "projects": ["~/code/3D/shelf-bracket", "~/code/3D/pen-holder"] }
```

A project is a folder made the designing-objects-in-code way, and the app
reads everything else from it, keeping nothing apart:

- `Makefile`: its targets are the Build list; the comment lines just above a
  target are its description. `PART ?=` or `PLATE ?=` names the variable the
  chosen part or plate is passed in (`make print PART=base_left`).
- `out/*.stl`: the parts; `out/assembled/*.stl`: the same parts where they go
  together (In Assembly); `out/*.png`: pictures (Studio).
- `out/print/*.gcode.3mf`: sliced plates, read for their time, grams,
  filament and objects (Metadata/slice_info.config) and picture.
- `print.json`: the recipe slice.py prints with (the Recipe tab).
- `print.json`'s `"parts"`: a part's or a plate's own spool. Picking a
  spool in the Part tab's Spool menu writes `{"spool": id, "colour":
  "#RRGGBB", "filament": profile}` under its name and slices it again: `make
  print-NAME` if the Makefile has that target (a plate of several parts,
  such as a plate named `test`), else `make print PART=NAME`. slice.py
  takes the entry named for the plate it writes (`--out NAME.gcode.3mf`), or
  for the one part it's of, over the recipe; the print goes from that
  spool's slot (the fullest that fits if it can't).

Printing from the app does what `send.py` does, with the same checks: the
slot whose spool matches what the plate asks for, enough left (1.1 × its
grams), the printer free; the file up to the printer's cache over FTPS, the
start over the app's MQTT connection, a line in `prints.jsonl`, and the
grams off the spool.

## Tweakable parameters

A constant at the top level of a project's Python whose comment says
`tweak` shows in Workshop's Parameters tab, for the person to change
without opening the file:

```python
WALL_T = 2.4      # wall thickness · tweak 1.6..4 step 0.2
ROUNDED = True    # round the corners · tweak
```

- The value must be a plain literal: a number, `True`/`False`, or a string.
  Constants worked out from others aren't shown.
- `tweak LOW..HIGH` gives it a slider; `step S` rounds it. The rest of the
  comment is its label.
- A change rewrites only that number in the file, keeping the comment where
  it was, and runs the Makefile's first target (plain `make`) to rebuild.
- With nothing marked, the tab lists design.py's plain constants, folded.

Mark the knobs a person would reach for (wall thickness, clearances,
heights), not measurements of real parts.

## MCP: the app for agents

While Workshop runs, it serves MCP over HTTP on the loopback only:

```
http://127.0.0.1:7350/mcp
```

(`claude mcp add --transport http --scope user workshop http://127.0.0.1:7350/mcp`;
`defaults write <bundle id> MCPServerPort` for another port.) Its tools do
what code can't: `snapshot` returns what the viewport shows (or the plate,
or a picture) as an image; `select` and `view` drive the window and camera;
`make` runs a target and returns its output; `get_parameters` and
`set_parameter` tweak and rebuild; `printer_status`, `spools`, `history` and
`slot_fits` read; `use_spool` picks a part's spool and slices it again;
`printer_control` pauses, resumes, sets the light and
speed, and, only while nothing prints, fans and temperatures. No tool
cancels or stops a print: that's the person's. `new_project` makes a project as the design kit's
`new.sh` does, with printing added and the template's sizes marked tweak;
`add_project` and `remove_project` change the list (never the files);
`list_files`, `read_file` and `write_file` work inside a project's folder
only (not `out/`), so an agent without the files at hand, over an ssh
tunnel, can still write design.py and `make` it. `print_plate` only asks: the app shows its print
popover and the person presses Print.
