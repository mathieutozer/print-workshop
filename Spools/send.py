"""send.py - Print a sliced job from the slot that has its filament

    python3 send.py JOB.gcode.3mf [--dry-run]

Reads what the job asks for (its Metadata/slice_info.config: material and
colour), finds the slot whose spool matches in the spool file
(~/.kiln/spools.json, AGENTS.md), shows you the job and the slot and asks
you, then sends it to the printer itself (bambu.py: the file over FTPS,
the start over MQTT, as Bambu Studio does in LAN mode) and watches it
start. Once it has started, the grams the job uses come off that spool's
remaining, which the Spools app shows at once.

It refuses, sending nothing, when no slot has the filament, the spool
hasn't enough left, the printer is printing or has an error to clear, or
there's nobody at a terminal to say yes. --dry-run stops before asking.
"""

import hashlib
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

SPOOLS = Path(os.environ.get("SPOOLS_FILE", Path.home() / ".kiln" / "spools.json"))
TRAYS = {"A1": 0, "A2": 1, "A3": 2, "A4": 3, "EXT": 254}
MATERIALS = ["PLA", "PETG", "ABS", "ASA", "TPU", "PA", "PC"]
MARGIN = 1.1           # a spool needs this much more than the job weighs


def family(material: str) -> str:
    """PETG-HF, PLA Basic: their family, as the Spools app compares them."""
    upper = material.strip().upper()
    for separator in "- ":
        first = upper.split(separator)[0]
        if first in MATERIALS:
            return first
    return upper


def rgb(hex_: str):
    text = hex_.strip().lstrip("#")
    if len(text) not in (6, 8) or not re.fullmatch(r"[0-9A-Fa-f]+", text):
        return None
    return tuple(int(text[i:i + 2], 16) for i in (0, 2, 4))


def same_colour(a: str, b: str) -> bool:
    """The Spools app's test (Hex.same): close enough to be one spool's colour."""
    x, y = rgb(a), rgb(b)
    if x is None or y is None:
        return False
    dr, dg, db = (x[i] - y[i] for i in range(3))
    mean = (x[0] + y[0]) / 2
    return math.sqrt((2 + mean / 256) * dr * dr + 4 * dg * dg + (2 + (255 - mean) / 256) * db * db) / 3 < 30


def filaments(job: Path):
    """What the job asks for: [(type, colour RRGGBB or "", grams)]."""
    with zipfile.ZipFile(job) as z:
        info = z.read("Metadata/slice_info.config").decode()
    found = []
    for tag in re.findall(r"<filament [^>]*>", info):
        attributes = dict(re.findall(r'(\w+)="([^"]*)"', tag))
        found.append((attributes.get("type", ""), attributes.get("color", "").lstrip("#").upper()[:6],
                      float(attributes.get("used_g", 0) or 0)))
    return found


def slots_for(spool_file: dict, material: str, colour: str):
    """The slots whose spool matches, fullest first."""
    spools = {s["id"].upper(): s for s in spool_file.get("spools", [])}
    matches = []
    for slot, spool_id in spool_file.get("slots", {}).items():
        spool = spools.get(str(spool_id).upper())
        if slot not in TRAYS or spool is None:
            continue
        if family(spool.get("material", "PLA")) != family(material):
            continue
        if colour and not same_colour(spool.get("colorHex", ""), colour):
            continue
        matches.append((slot, spool))
    return sorted(matches, key=lambda m: -m[1].get("remaining", 1) * m[1].get("weightGrams", 1000))


PRINTS = SPOOLS.parent / "prints.jsonl"


def log_start(job: Path, slot: str, spool: dict, grams: float):
    """A line in the log of jobs (prints.jsonl, beside the spool file),
    which the Spools app shows, and marks finished or failed when it sees."""
    import time
    line = {"name": job.name.removesuffix(".gcode.3mf"), "file": str(job), "slot": slot, "grams": round(grams, 1),
            "spool": f"{spool.get('filament', '')} · {spool.get('colorName', '')}".strip(" ·"),
            "started": time.time()}
    with open(PRINTS, "a") as f:
        f.write(json.dumps(line) + "\n")


def write(spool_file: dict):
    """As AGENTS.md asks: a whole new file, renamed over the old."""
    with tempfile.NamedTemporaryFile("w", dir=SPOOLS.parent, suffix=".json", delete=False) as f:
        json.dump(spool_file, f, indent=2, sort_keys=True)
    os.replace(f.name, SPOOLS)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dry_run = "--dry-run" in sys.argv
    if len(args) != 1:
        raise SystemExit(__doc__)
    job = Path(args[0]).resolve()
    if not job.exists():
        raise SystemExit(f"No {job}: slice it first (make print)")
    if not SPOOLS.exists():
        raise SystemExit(f"No spool file at {SPOOLS}: add your spools in the Spools app")
    asks = filaments(job)
    if len(asks) != 1:
        raise SystemExit(f"{job.name} uses {len(asks)} filaments; send.py prints one-filament jobs only")
    material, colour, grams = asks[0]

    spool_file = json.loads(SPOOLS.read_text())
    matches = slots_for(spool_file, material, colour)
    wanted = f"{material}{' #' + colour if colour else ''}"
    if not matches:
        raise SystemExit(f"No slot has {wanted}, which {job.name} asks for. Load it, and drag it onto its "
                         "slot in the Spools app.")
    slot, spool = matches[0]
    left = spool.get("remaining", 1) * spool.get("weightGrams", 1000)
    name = f"{spool.get('filament', material)} · {spool.get('colorName') or '#' + spool.get('colorHex', '')}"
    if left < grams * MARGIN:
        raise SystemExit(f"{slot} has {name}, but about {left:.0f} g of it: {job.name} needs {grams:.0f} g. "
                         "Load a fuller spool, or correct its remaining in the Spools app.")
    print(f"{job.name}: {grams:.0f} g of {wanted}, from {slot} ({name}, about {left:.0f} g left)", flush=True)

    import bambu
    p = bambu.printer()
    mqtt = bambu.MQTT(p)
    try:
        state = mqtt.status()
        print(f"The printer: {bambu.describe(state)}")
        if state.get("gcode_state") in bambu.PRINTING:
            raise SystemExit("It's busy with a print: nothing was sent")
        if state.get("print_error"):
            raise SystemExit("It has an error to clear first, on its screen: nothing was sent")
        if dry_run:
            print(f"Dry run: it would print from {slot}, and {slot} would go down by {grams:.0f} g")
            return
        if not sys.stdin.isatty():
            raise SystemExit("Run this in Terminal: it asks you before it prints, and nobody's here to ask")
        if input(f"Print {job.name} from {slot} now? [y/N] ").strip().lower() not in ("y", "yes"):
            raise SystemExit("Nothing was sent")

        print(f"Uploading {job.name}…", flush=True)
        name = bambu.upload(p, job)
        md5 = hashlib.md5(job.read_bytes()).hexdigest()
        external = slot == "EXT"
        mqtt.publish({"print": {
            "sequence_id": "1", "command": "project_file", "param": "Metadata/plate_1.gcode",
            "subtask_name": job.name.removesuffix(".gcode.3mf"), "file": "",
            "url": f"ftp://cache/{name}",        # the P2S's form (Kiln measured: file:/// is refused)
            "md5": md5, "bed_type": "auto", "timelapse": False, "bed_leveling": True,
            "flow_cali": True, "vibration_cali": False, "layer_inspect": False,
            "use_ams": not external, "ams_mapping": [] if external else [TRAYS[slot]],
            "profile_id": "0", "project_id": "0", "subtask_id": "0", "task_id": "0",
        }})
        started = False
        for report in mqtt.reports(45):
            now = report.get("print", {})
            if now.get("print_error"):
                raise SystemExit(f"The printer wouldn't start it: {bambu.describe({**state, **now})}. "
                                 "Clear it on the screen; the spool file is unchanged")
            if now.get("gcode_state") in ("PREPARE", "RUNNING", "SLICING"):
                started = True
                break
        if not started:
            raise SystemExit("The printer didn't say it started within 45 s: look at its screen. "
                             "The spool file is unchanged")
        print(f"Started: {job.name} from {slot}")
        log_start(job, slot, spool, grams)
    finally:
        mqtt.close()

    # Fresh from disk, in case the app or an agent wrote it meanwhile.
    spool_file = json.loads(SPOOLS.read_text())
    for s in spool_file.get("spools", []):
        if s["id"].upper() == spool["id"].upper():
            weight = s.get("weightGrams", 1000) or 1000
            s["remaining"] = round(max(0.0, s.get("remaining", 1) - grams / weight), 4)
            write(spool_file)
            print(f"{slot}: {s['remaining'] * weight:.0f} g left in the record")
            break


if __name__ == "__main__":
    main()
