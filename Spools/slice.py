"""slice.py - Slice a part or a plate for the P2S, without opening Bambu Studio

    python3 slice.py [--settings print.json] [--out JOB.gcode.3mf] PART.stl|PLATE.3mf ...

Bambu Studio's own slicer, run from the command line with Bambu's own
profiles for the printer (and the G-code routines it keeps beside them:
start, end, filament change, layer change, timelapse), so a job starts the
way the printer expects. STLs are laid out on the plate for you; a 3mf
plate is taken as laid out. Writes JOB.gcode.3mf, which send.py prints,
and says how long it takes and what it weighs.

The settings file (JSON, every key optional) changes Bambu's defaults:

    {
      "printer": "Bambu Lab P2S 0.4 nozzle",
      "process": "0.20mm Standard @BBL P2S",
      "filament": "Bambu PLA Basic @BBL P2S",
      "colour": "#D9D6CF",          the colour the job asks for; null for any
      "settings": {"wall_loops": "3"},          the process's, by Bambu's names
      "filament_settings": {"nozzle_temperature": 250},   the filament's
      "objects": {"badge": {"brim_type": "outer_only"}},   one object's
      "pause_before": 1.8,          pause before the layer that ends here (mm)
      "parts": {"button": {"colour": "#D43A2F", "filament": "Generic PLA @BBL P2S",
                           "spool": "<id in spools.json>"}}
    }

"parts" gives one part, or one plate, its own spool: when the job is
named for it (--out button.gcode.3mf, or button.stl alone), its colour,
filament, process and settings take the place of the rest. The Spools app
writes it when a spool is picked for a part or plate; the spool's id is
for the app, which prints from the slot that spool is in.

Nothing but Python and Bambu Studio is needed.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

APP = Path(os.environ.get("BAMBU_STUDIO", "/Applications/BambuStudio.app"))
PROFILES = APP / "Contents" / "Resources" / "profiles" / "BBL"

DEFAULTS = {
    "printer": "Bambu Lab P2S 0.4 nozzle",
    "process": "0.20mm Standard @BBL P2S",
    "filament": "Bambu PLA Basic @BBL P2S",
    "colour": None,
    "settings": {"curr_bed_type": "Textured PEI Plate"},
    "filament_settings": {},
    "objects": {},
    "pause_before": None,
}


def profile(kind: str, name: str) -> dict:
    """One of Bambu's profiles with all it inherits, and the G-code the app
    keeps beside a printer in its "<name> template <setting>" files (the
    command-line slicer doesn't read those itself, and without them a job
    gets a generic start routine, not the printer's)."""
    path = PROFILES / kind / f"{name}.json"
    if not path.exists():
        raise SystemExit(f"Bambu Studio has no {kind} profile called {name!r}")
    own = json.loads(path.read_text())
    parent = own.pop("inherits", None)
    settings = profile(kind, parent) if parent else {}
    settings.update(own)
    for template in sorted((PROFILES / kind).glob(f"{name} template *.json")):
        for key, value in json.loads(template.read_text()).items():
            if key not in ("name", "type", "from", "inherits", "instantiation", "setting_id"):
                settings[key] = value
    return settings


def model_id(printer: str) -> str:
    """The printer's model id ("N7" for the P2S), which the app writes into
    a job's slice info and the command line leaves empty."""
    machine = profile("machine", printer)
    model = machine.get("printer_model", "")
    path = PROFILES / "machine" / f"{model}.json"
    return json.loads(path.read_text()).get("model_id", "") if path.exists() else ""


def run_slicer(*args, cwd: Path):
    done = subprocess.run([str(APP / "Contents" / "MacOS" / "BambuStudio"), *map(str, args)],
                          cwd=cwd, capture_output=True, text=True)
    if done.returncode != 0:
        lines = [l for l in (done.stdout + done.stderr).splitlines() if "error" in l.lower()]
        raise SystemExit(f"Bambu Studio's slicer failed ({done.returncode}):\n" + "\n".join(lines[-10:]))


def rewrite(path: Path, change):
    """Rewrites a 3mf: change(name, data) gives each file's new data, and
    change(None, None) any files to add, as {name: data}."""
    with tempfile.NamedTemporaryFile(dir=path.parent, suffix=".3mf", delete=False) as f:
        temp = Path(f.name)
    with zipfile.ZipFile(path) as zin, zipfile.ZipFile(temp, "w", zipfile.ZIP_DEFLATED) as zout:
        for item in zin.infolist():
            data = change(item.filename, zin.read(item.filename))
            if data is not None:
                zout.writestr(item, data)
        for name, data in (change(None, None) or {}).items():
            zout.writestr(name, data)
    temp.replace(path)


def object_settings(config: str, overrides: dict) -> str:
    """model_settings.config with each object's own settings after its name.
    An object is matched by its name, or its file's name without .stl."""
    def add(match):
        name = match[2]
        settings = overrides.get(name) or overrides.get(re.sub(r"\.stl$", "", name, flags=re.I), {})
        return match[0] + "".join(f'\n{match[1]}<metadata key="{k}" value="{v}"/>' for k, v in settings.items())
    return re.sub(r'(?m)^(\s*)<metadata key="name" value="([^"]+)"/>(?=\s*<metadata key="extruder")', add, config)


def pause_xml(top_z: float) -> str:
    return f"""<?xml version="1.0" encoding="utf-8"?>
<custom_gcodes_per_layer>
<plate>
<plate_info id="1"/>
<layer top_z="{top_z:.2f}" type="1" extruder="1" color="" extra="" gcode="M400 U1"/>
<mode value="SingleExtruder"/>
</plate>
</custom_gcodes_per_layer>
"""


def slice_job(inputs, out: Path, settings: dict) -> dict:
    """Slices the inputs into out and returns what it found: objects, seconds,
    grams, pauses and the slicer's warnings."""
    options = {**DEFAULTS, **settings, "settings": {**DEFAULTS["settings"], **settings.get("settings", {})}}
    inputs = [Path(i).resolve() for i in inputs]
    for i in inputs:
        if not i.exists():
            raise SystemExit(f"No {i}")
    out = Path(out).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    arrange = 0 if all(i.suffix.lower() == ".3mf" for i in inputs) else 1
    with tempfile.TemporaryDirectory(dir=out.parent) as work:
        work = Path(work)
        printer = profile("machine", options["printer"])
        process = profile("process", options["process"])
        filament = profile("filament", options["filament"])
        process.update(options["settings"])
        # The filament's own, such as its temperatures: Bambu keeps one per
        # nozzle variant in a list, so each value goes to all of them.
        for key, value in options["filament_settings"].items():
            old = filament.get(key)
            filament[key] = [str(value)] * len(old) if isinstance(old, list) else str(value)
        filament["filament_colour"] = [options["colour"] or ""]
        for name, values in (("printer", printer), ("process", process), ("filament", filament)):
            values["from"] = "system"
            values.pop("instantiation", None)
            (work / f"{name}.json").write_text(json.dumps(values, indent=1))

        # A project of the plate with those settings, then each object's
        # own and the pause put in it, then sliced.
        project = work / "project.3mf"
        run_slicer("--arrange", arrange, "--orient", 0,
                   "--load-settings", f"{work / 'printer.json'};{work / 'process.json'}",
                   "--load-filaments", work / "filament.json",
                   "--export-3mf", project, *inputs, cwd=work)
        with zipfile.ZipFile(project) as z:
            objects = re.findall(r'<object id="\d+">\s*<metadata key="name" value="([^"]+)"/>',
                                 z.read("Metadata/model_settings.config").decode())
        pause = options["pause_before"]

        def add(name, data):
            if name is None:
                return {"Metadata/custom_gcode_per_layer.xml": pause_xml(pause)} if pause else {}
            if name == "Metadata/model_settings.config":
                return object_settings(data.decode(), options["objects"]).encode()
            return data
        rewrite(project, add)

        run_slicer("--slice", 0, "--export-3mf", out, project, cwd=work)
        result = json.loads((work / "result.json").read_text()) if (work / "result.json").exists() else {}

    model = model_id(options["printer"])
    rewrite(out, lambda name, data: None if name is None else (
        data.replace(b'key="printer_model_id" value=""', f'key="printer_model_id" value="{model}"'.encode())
        if name == "Metadata/slice_info.config" else data))
    with zipfile.ZipFile(out) as z:
        info = z.read("Metadata/slice_info.config").decode()
    return {
        "objects": objects,
        "seconds": int(re.search(r'key="prediction" value="(\d+)"', info)[1]),
        "grams": float(re.search(r'key="weight" value="([\d.]+)"', info)[1]),
        "pauses": int(re.search(r'key="pause_count" value="(\d+)"', info)[1]),
        "warnings": [p["warning_message"] for p in result.get("sliced_plates", []) if p.get("warning_message")],
    }


def for_part(settings: dict, inputs, out=None) -> dict:
    """The settings for a job: the entry in "parts" named for the plate it
    makes, or for the one part it's of, over the rest."""
    parts = settings.get("parts") or {}
    def stem(path):
        return re.sub(r"(\.gcode)?\.(stl|3mf)$", "", Path(path).name, flags=re.I)
    names = ([stem(out)] if out else []) + ([stem(inputs[0])] if len(inputs) == 1 else [])
    own = next((parts[n] for n in names if n in parts), None)
    if not own:
        return settings
    merged = {**settings, **{k: v for k, v in own.items() if k not in ("settings", "spool")}}
    merged["settings"] = {**settings.get("settings", {}), **own.get("settings", {})}
    return merged


def report(out: Path, found: dict, root: Path = None):
    shown = out.relative_to(root) if root and out.is_relative_to(root) else out
    s = found["seconds"]
    print(f"{shown}: {', '.join(found['objects'])}; {s // 3600}h {s % 3600 // 60:02d}m, {found['grams']:.0f} g")
    for warning in found["warnings"]:
        print(f"  The slicer says: {warning}")


def main():
    args, settings, out = sys.argv[1:], {}, None
    if "--settings" in args:
        i = args.index("--settings")
        settings = json.loads(Path(args[i + 1]).read_text())
        del args[i:i + 2]
    if "--out" in args:
        i = args.index("--out")
        out = Path(args[i + 1])
        del args[i:i + 2]
    if not args:
        raise SystemExit(__doc__)
    out = out or Path(args[0]).with_name(re.sub(r"\.(stl|3mf)$", "", Path(args[0]).name, flags=re.I) + ".gcode.3mf")
    found = slice_job(args, out, for_part(settings, args, out))
    report(out.resolve(), found, Path.cwd())
    if found["pauses"]:
        print(f"  It pauses before the layer ending at {settings['pause_before']:.2f} mm.")


if __name__ == "__main__":
    main()
