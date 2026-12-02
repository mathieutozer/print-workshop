"""bambu.py - Talk to the Bambu printer on the LAN directly, no Kiln in between

What Bambu Studio itself does in LAN mode: files over the printer's FTPS
(port 990, implicit TLS), commands and reports over its MQTT (port 8883,
TLS), both signed in as bblp with the printer's access code. The address,
serial and access code come from Kiln's config (~/.kiln/config.yaml), where
`kiln auth` put them, and are never printed.

Python's standard library only: a minimal MQTT 3.1.1 client (connect,
subscribe, publish at QoS 0), and curl for the upload.
"""

import json
import os
import random
import re
import socket
import ssl
import struct
import subprocess
import tempfile
import time
from pathlib import Path

CONFIG = Path.home() / ".kiln" / "config.yaml"


def printer() -> dict:
    """The active printer in Kiln's config: host, serial, access_code."""
    if not CONFIG.exists():
        raise SystemExit(f"No {CONFIG}: add the printer with kiln auth first")
    active, current, printers = None, None, {}
    for line in CONFIG.read_text().splitlines():
        indent = len(line) - len(line.lstrip(" "))
        text = line.strip()
        if not text or text.startswith("#") or ":" not in text:
            continue
        key, _, value = text.partition(":")
        value = value.strip().strip("'\"")
        if indent == 0:
            current = None
            if key == "active_printer":
                active = value
        elif indent == 2 and not value:
            current = key
        elif indent == 4 and current:
            printers.setdefault(current, {})[key] = value
    found = printers.get(active) or next(iter(printers.values()), None)
    if not found or not all(found.get(k) for k in ("host", "serial", "access_code")):
        raise SystemExit(f"{CONFIG} has no printer with a host, serial and access code")
    found["host"] = re.sub(r"^https?://", "", found["host"])
    return found


# MARK: MQTT

def _varint(n: int) -> bytes:
    out = bytearray()
    while True:
        byte, n = n % 128, n // 128
        out.append(byte | (0x80 if n else 0))
        if not n:
            return bytes(out)


def _string(s: str) -> bytes:
    data = s.encode()
    return struct.pack("!H", len(data)) + data


class MQTT:
    """Just enough MQTT to read the printer's reports and send it commands."""

    def __init__(self, p: dict, timeout: float = 10):
        self.p = p
        context = ssl.create_default_context()
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE        # the printer's certificate is its own, self-signed
        raw = socket.create_connection((p["host"], 8883), timeout=timeout)
        self.sock = context.wrap_socket(raw, server_hostname=p["host"])
        self.buffer = b""
        client = f"spools-{random.randrange(1 << 30):x}"
        body = _string("MQTT") + bytes([4, 0xC2]) + struct.pack("!H", 60) + _string(client) \
            + _string("bblp") + _string(p["access_code"])
        self.sock.sendall(bytes([0x10]) + _varint(len(body)) + body)
        kind, payload = self._packet()
        if kind != 0x20 or len(payload) < 2 or payload[1] != 0:
            raise SystemExit("The printer refused the connection: is the access code right, and LAN mode on?")
        self.report = f"device/{p['serial']}/report"
        self.request = f"device/{p['serial']}/request"
        body = struct.pack("!H", 1) + _string(self.report) + bytes([0])
        self.sock.sendall(bytes([0x82]) + _varint(len(body)) + body)

    def _read(self, n: int) -> bytes:
        while len(self.buffer) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("The printer closed the connection")
            self.buffer += chunk
        data, self.buffer = self.buffer[:n], self.buffer[n:]
        return data

    def _packet(self):
        header = self._read(1)[0]
        length, shift = 0, 0
        while True:
            byte = self._read(1)[0]
            length += (byte & 0x7F) << shift
            shift += 7
            if not byte & 0x80:
                break
        return header & 0xF0, self._read(length)

    def publish(self, message: dict):
        body = _string(self.request) + json.dumps(message).encode()
        self.sock.sendall(bytes([0x30]) + _varint(len(body)) + body)

    def reports(self, seconds: float):
        """The printer's report messages for that long, as dicts."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.sock.settimeout(max(0.1, end - time.monotonic()))
            try:
                kind, payload = self._packet()
            except (socket.timeout, TimeoutError):
                return
            if kind == 0x30:
                topic_length = struct.unpack("!H", payload[:2])[0]
                try:
                    yield json.loads(payload[2 + topic_length:])
                except ValueError:
                    continue

    def status(self, seconds: float = 8) -> dict:
        """The printer's full status (it answers pushall with everything)."""
        self.publish({"pushing": {"sequence_id": "0", "command": "pushall"}})
        for report in self.reports(seconds):
            state = report.get("print", {})
            if "gcode_state" in state:
                return state
        raise SystemExit("The printer didn't send its status")

    def close(self):
        try:
            self.sock.sendall(bytes([0xE0, 0]))
            self.sock.close()
        except OSError:
            pass


# MARK: Files

def upload(p: dict, local: Path, folder: str = "cache") -> str:
    """Puts the file in the printer's folder over FTPS, by curl, the access
    code in a netrc file only this user can read, not on the command line.
    Returns its name there."""
    with tempfile.NamedTemporaryFile("w", suffix=".netrc", delete=False) as f:
        f.write(f"machine {p['host']} login bblp password {p['access_code']}\n")
        netrc = f.name
    os.chmod(netrc, 0o600)
    try:
        done = subprocess.run(["curl", "-s", "-S", "-k", "--ssl-reqd", "--netrc-file", netrc,
                               "--connect-timeout", "20", "-T", str(local),
                               f"ftps://{p['host']}:990/{folder}/{local.name}"],
                              capture_output=True, text=True, timeout=600)
        if done.returncode != 0:
            raise SystemExit(f"Uploading to the printer failed: {done.stderr.strip()}")
        listing = subprocess.run(["curl", "-s", "-k", "--ssl-reqd", "--netrc-file", netrc,
                                  f"ftps://{p['host']}:990/{folder}/"],
                                 capture_output=True, text=True, timeout=60).stdout
    finally:
        os.unlink(netrc)
    size = local.stat().st_size
    if not any(line.split()[-1:] == [local.name] and str(size) in line.split() for line in listing.splitlines()):
        raise SystemExit(f"{local.name} isn't on the printer at its full size after the upload")
    return local.name


# MARK: States

PRINTING = {"RUNNING", "PREPARE", "PAUSE", "SLICING"}


def describe(state: dict) -> str:
    words = state.get("gcode_state", "?")
    error = state.get("print_error") or 0
    if error:
        words += f", error {int(error):08X}"
    hms = state.get("hms") or []
    if hms:
        def code(h):
            digits = f"{int(h.get('attr', 0)):08X}{int(h.get('code', 0)):08X}"
            return "-".join(digits[i:i + 4] for i in range(0, 16, 4))
        words += ", " + ", ".join(f"HMS {code(h)}" for h in hms)
    return words
