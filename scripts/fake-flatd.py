#!/usr/bin/env python3
"""A fake flatd for Arestia on the simulator and in screenshots: the flat service's contract as the app sees it
(HTTPS only, with an identity the app pins through a pairing code; REST, the event stream over a WebSocket, Bonjour as
`_flatd._tcp`) with made-up devices, and a stand-in 3D page at `/viewer` that speaks the viewer's bridge (BRIDGE.md v1).
The viewer answers with a quoted ETag and Cache-Control: no-store, or an empty 304 for a matching If-None-Match.
Standard library only; Bonjour through macOS's own `dns-sd`, the identity's key and certificate through `openssl`.

    python3 scripts/fake-flatd.py                      # port 8790, Bonjour name "flatd (fake)"
    python3 scripts/fake-flatd.py --port 8791 --no-bonjour --travel 8 --extra
    python3 scripts/fake-flatd.py --no-rename          # as a flatd before v1.3: PATCH answers 405, no default_label
    python3 scripts/fake-flatd.py --no-tiles           # omit the v1.10 tile field and the Lamp scene
    python3 scripts/fake-flatd.py --pairing            # only print the pairing code (same options), and exit

It prints its pairing code, the JSON the real `flatd pair` shows as a QR code:
`{"url": "https://127.0.0.1:8790", "token": …, "spki_sha256": …}`. In the simulator: copy it
(`xcrun simctl pbcopy <udid>`) and paste it on Arestia's connect screen. Or skip the screen:
    xcrun simctl launch <udid> de.ares-empire.arestia -flatdPairing '<the code>'
The unit tests' live suite takes the same code (`ArestiaTests/TrustTests.swift`, `LiveFlatdTests`).

Its identity (a P-256 key and a self-signed certificate, made on first use) is kept in `build/fake-flatd/` (not in
git), so a pairing survives a restart; `--new-identity` makes another, as if flatd had lost its key (the app must then
refuse to talk to it until paired again). The test hooks need `curl -k https://…` now.

Never the real flatd: it runs on its own port (not 8787/8788) with its own key, and no real device is behind it.

Made-up devices: Fan 1, Fan 2 (plugs with timers), Desk lamp (a light), Blind 1 (with a favourite spot), Blind 2
(without), Corridor light (a dimmer) and Corridor motion (its sensor); `--extra` adds Plug 1. The climate devices:
five temperature sensors (Desk and Bed count for the flat; Kitchen is offline; Hall is online; Mobile sensor can
be placed with `PATCH {"room": …}`), a radiator thermostat (a target sent is pending for `--trv-confirm` seconds,
then reported) and two door contacts (Balcony door open, Front door closed with a low battery). Every device can be renamed (`PATCH /api/devices/{id}` with `{"label": …}`, kept in
memory until a restart or /fake/reset; every stream hears a `device` event). Mode `cooking` (both fans on and Blind 1 up; ended: fans off, Blind 1 to its favourite), scenes `air_out` (both
fans for 30 min, Blind 1 up) and `all_down`. Blinds travel 100 % in `--travel` seconds and report every second.

For a page that is not public (the real 3D viewer), `--viewer <file>` reads it at each /viewer request, and
`--devices <file>` gives the devices that page knows. Both stay local files, never in this repo. With either, the fake
listens on 127.0.0.1 only, without Bonjour, and makes up a fresh key (printed) unless --host and --key say otherwise.

Test hooks (with the key, like everything else): POST /fake/press?id=<rollo>&command=up|down (a wall switch, source
`device`), POST /fake/switch?id=<fan>&on=1|0 (the plug's own button), POST /fake/online?id=<id>&online=0|1,
GET or POST /fake/motion?on=1|0 (start or end corridor motion),
POST /fake/fail?id=<id> (its next command answers 504; for the thermostat: not sent, and a target still pending is
cleared, as flatd does), POST /fake/drop (closes every
event stream), POST /fake/door?id=<contact>&leaf=closed|tilted|open, POST /fake/pending?id=<trv>&target=<n> (a target
on its way that is never reported), POST /fake/ignore?id=<trv> (the thermostat never reports the next target: after
`--trv-confirm` seconds flatd gives up, `pending_target_c` back to null and `target_c` as it was),
POST /fake/reset (back to the start state, the names too), GET /fake/requests (how many requests arrived so far, this one included).

The alarm supports leaving, home and away. Use POST /fake/alarm?state=… to stage a card,
POST /fake/alarm-expire to finish a running exit timer, and POST /fake/online?id=contact:door_1&online=0
to show an offline contact, or start with --offline-contact. --no-alarm hides the card, --remote-listener refuses disarm,
and --alarm-report-down simulates unavailable remote alerts. For B447, --turn-off-remote-port starts a second
loopback TLS listener sharing the alarm and enrolled key. POST /fake/turn-off-grant issues a simulated setup code
and POST /fake/turn-off-revoke clears the simulated enrolment, both on loopback home only. The fake logs requests
without their code or signatures.
"""
from __future__ import annotations

import argparse
import base64
import copy
import datetime as dt
import hashlib
import json
import os
import re
import secrets
import select
import signal
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlparse
from zoneinfo import ZoneInfo

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
DEFAULT_KEY = "fakeflatd0123456789abcdef"   # letters and digits, no y or z: typed the same on a German keyboard


def now_iso(at: float | None = None) -> str:
    """flatd's form: UTC with microseconds and a Z ("2026-11-19T18:02:11.123456Z")."""
    moment = dt.datetime.fromtimestamp(at if at is not None else time.time(), dt.timezone.utc)
    return moment.strftime("%Y-%m-%dT%H:%M:%S.%fZ")


DAYS = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")
PLAN_DAYS = {
    "every_day": ("every_day",) * 7,
    "weekdays_weekend": ("weekdays",) * 5 + ("weekend",) * 2,
    "each_day": DAYS,
}
DAY_MINUTES = 1440


def clock_minute(value):
    if not isinstance(value, str) or not re.fullmatch(r"(?:[01][0-9]|2[0-3]):[0-5][0-9]", value):
        return None
    return int(value[:2]) * 60 + int(value[3:])


class InvalidMotionSettings(ValueError):
    def __init__(self, kind: str, message: str, **location):
        super().__init__(message)
        self.problem = {"kind": kind, **location}


def validate_schedule(schedule) -> dict:
    if not isinstance(schedule, dict) or set(schedule) != {"mode", "plans"}:
        raise InvalidMotionSettings("field", "A schedule needs mode and plans")
    mode, plans = schedule["mode"], schedule["plans"]
    if not isinstance(mode, str) or mode not in PLAN_DAYS:
        raise InvalidMotionSettings("mode", "Unknown schedule mode")
    days = PLAN_DAYS[mode]
    if not isinstance(plans, dict) or set(plans) != set(days):
        raise InvalidMotionSettings("field", "The plans must match the schedule mode")

    normalized = {}
    spans = {}
    fields = {"name", "from", "to", "motion", "brightness", "stay_on_s", "only_when_dark"}
    for plan in dict.fromkeys(days):
        phases = plans[plan]
        if not isinstance(phases, list):
            raise InvalidMotionSettings("field", "A plan must be an array of phases", plan=plan)
        if len(phases) > 8:
            raise InvalidMotionSettings("too_many", "A plan can contain at most eight phases", plan=plan)
        normalized[plan] = []
        spans[plan] = []
        for i, phase in enumerate(phases):
            location = {"plan": plan, "phase": i}
            if not isinstance(phase, dict) or set(phase) != fields:
                raise InvalidMotionSettings("field", "A phase must contain exactly the required fields", **location)
            name = phase["name"]
            name = unicodedata.normalize("NFC", name.strip()) if isinstance(name, str) else ""
            if not 1 <= len(name) <= 40 or any(unicodedata.category(c) in ("Cc", "Cs", "Zl", "Zp") for c in name):
                raise InvalidMotionSettings("name", "Invalid phase name", **location)
            start, end = clock_minute(phase["from"]), clock_minute(phase["to"])
            if start is None or end is None:
                raise InvalidMotionSettings("time", "Phase times must be HH:MM", **location)
            if start == end:
                raise InvalidMotionSettings("same_times", "Phase start and end must differ", **location)
            brightness, stay_on = phase["brightness"], phase["stay_on_s"]
            if type(brightness) is not int or not 1 <= brightness <= 100:
                raise InvalidMotionSettings("brightness", "Phase brightness must be an integer from 1 to 100", **location)
            if type(stay_on) is not int or not 0 <= stay_on <= 3600:
                raise InvalidMotionSettings("stay_on", "stay_on_s must be an integer from 0 to 3600", **location)
            if type(phase["motion"]) is not bool or type(phase["only_when_dark"]) is not bool:
                raise InvalidMotionSettings("field", "motion and only_when_dark must be booleans", **location)
            normalized[plan].append({**phase, "name": name})
            spans[plan].append((start, end))

    # Check each day together with overnight phases from the previous day.
    for day, plan in enumerate(days):
        previous = days[day - 1]
        intervals = [(start, end if start < end else DAY_MINUTES, plan, i)
                     for i, (start, end) in enumerate(spans[plan])]
        intervals += [(0, end, previous, i) for i, (start, end) in enumerate(spans[previous]) if 0 < end < start]
        intervals.sort()
        for (_, end, first, i), (start, _, second, j) in zip(intervals, intervals[1:]):
            if start < end:
                raise InvalidMotionSettings("overlap", "Phases overlap", plan=second, phase=j,
                                            other={"plan": first, "phase": i})
    return {"mode": mode, "plans": {plan: sorted(phases, key=lambda phase: phase["from"])
                                   for plan, phases in normalized.items()}}


def validate_motion_patch(body) -> dict:
    fields = {"enabled", "manual_brightness", "schedule", "revision"}
    if not isinstance(body, dict) or not body or set(body) - fields:
        raise InvalidMotionSettings("field", "Expected enabled, manual_brightness or a schedule with its revision")
    if ("revision" in body) != ("schedule" in body):
        raise InvalidMotionSettings("field", "Send revision with a schedule only")
    if "revision" in body and (type(body["revision"]) is not int or body["revision"] < 1):
        raise InvalidMotionSettings("field", "revision must be a positive integer")
    if "enabled" in body and type(body["enabled"]) is not bool:
        raise InvalidMotionSettings("field", "enabled must be a boolean")
    if "manual_brightness" in body:
        brightness = body["manual_brightness"]
        if type(brightness) is not int or not 1 <= brightness <= 100:
            raise InvalidMotionSettings("brightness", "manual_brightness must be an integer from 1 to 100")
    if "schedule" in body:
        return {**body, "schedule": validate_schedule(body["schedule"])}
    return body


class Flat:
    """The made-up flat: devices, modes, scenes, timers and blinds that move."""

    def __init__(self, travel: float, extra: bool, devices: list[dict] | None = None, renames: bool = True,
                 trv_confirm: float = 8, tiles: bool = True, alarm: bool = True, entry_grace: float = 90,
                 report_ok: bool = True, offline_contact: bool = False, trv_target: float = 21.0):
        self.travel = travel
        self.has_alarm = alarm               # False: a flatd without `[alarm]` (or before v1.11)
        self.entry_grace = entry_grace
        self.report_ok = report_ok
        self.offline_contact = offline_contact
        self.trv_confirm = trv_confirm      # seconds until the made-up thermostat "reports" a target sent to it
        self.trv_target = trv_target
        self.extra = extra
        self.renames = renames               # False: a flatd before v1.3 (no renaming, no default_label)
        self.tiles = tiles
        self.custom = devices                # --devices: ids and names from a local file instead of the made-up ones
        self.lock = threading.RLock()
        self.listeners: list = []          # callables taking an event dict
        self.fail_next: set[str] = set()
        self.requests_seen = 0             # HTTP requests received (after TLS), for GET /fake/requests
        self.reset()

    def reset(self) -> None:
        with self.lock:
            switch = lambda: {"on": False, "off_at": None, "online": True, "power_w": 0.0, "updated_at": now_iso()}
            self.devices = {
                "fan:fan_1": {"id": "fan:fan_1", "kind": "fan", "label": "Fan 1", "room": "living",
                              "driver": "fake", "controls": ["on", "for_s"], "state": switch()},
                "fan:fan_2": {"id": "fan:fan_2", "kind": "fan", "label": "Fan 2", "room": "kitchen",
                              "driver": "fake", "controls": ["on", "for_s"], "state": switch()},
                "light:desk_lamp": {"id": "light:desk_lamp", "kind": "light", "label": "Desk lamp", "room": "living",
                                    "driver": "fake", "controls": ["on", "for_s"], "state": switch()},
                "rollo:blind_1": {"id": "rollo:blind_1", "kind": "rollo", "label": "Blind 1", "room": "living",
                                  "driver": "fake", "controls": ["command", "position"],
                                  "state": {"position": 60, "moving": None, "target": None, "favourite": 60,
                                            "online": True, "updated_at": now_iso()}},
                "rollo:blind_2": {"id": "rollo:blind_2", "kind": "rollo", "label": "Blind 2", "room": "living",
                                  "driver": "fake", "controls": ["command", "position"],
                                  "state": {"position": 0, "moving": None, "target": None, "favourite": None,
                                            "online": True, "updated_at": now_iso()}},
            }
            if self.extra:
                self.devices["plug:plug_1"] = {"id": "plug:plug_1", "kind": "plug", "label": "Plug 1",
                                               "room": "hall", "driver": "fake", "controls": ["on", "for_s"],
                                               "state": switch()}
            if self.custom is not None:
                self.devices = {}
                for entry in self.custom:
                    kind = entry.get("kind") or entry["id"].split(":")[0]
                    if kind == "rollo":
                        state = {"position": entry.get("position", 0), "moving": None, "target": None,
                                 "favourite": entry.get("favourite"), "online": True, "updated_at": now_iso()}
                        controls = ["command", "position"]
                    else:
                        state, controls = switch(), ["on", "for_s"]
                    self.devices[entry["id"]] = {"id": entry["id"], "kind": kind, "label": entry.get("label", entry["id"]),
                                                 "room": entry.get("room"), "driver": "fake", "controls": controls,
                                                 "state": state}
            # The config's names (contract v1.3: `default_label`; a rename only changes `label`).
            for device in self.devices.values():
                if self.renames:
                    device["default_label"] = device["label"]
            # Cooking: every fan and the first blind with a favourite spot (the contract's shape, whatever the ids).
            fans = [i for i, d in self.devices.items() if d["kind"] == "fan"]
            blinds = [i for i, d in self.devices.items() if d["kind"] == "rollo"]
            self.cooking_blind = next((i for i in blinds if self.devices[i]["state"].get("favourite") is not None),
                                      blinds[0] if blinds else None)
            near = fans + ([self.cooking_blind] if self.cooking_blind else [])
            self.modes = {"cooking": {"id": "cooking", "label": "Cooking", "active": False, "since": None,
                                      "devices": near}}
            self.scenes = {
                "air_out": {"id": "air_out", "label": "Air out", "devices": near},
                "all_down": {"id": "all_down", "label": "All blinds down", "devices": blinds},
            }
            if self.tiles:
                self.modes["cooking"]["tile"] = 1
                for scene in self.scenes.values():
                    scene["tile"] = None
                lamp = next((i for i, d in self.devices.items() if d["kind"] == "light"), None)
                if lamp is not None:
                    self.scenes["sample_lamp"] = {"id": "sample_lamp", "label": "Lamp", "devices": [lamp], "tile": 2}
            self.motion_lights = {}
            self.fades: dict[str, float] = {}
            if self.custom is None and self.renames:
                self.seed_motion_light(switch())
                self.seed_climate()
            self.timers: dict[str, float] = {}       # switch id -> when it goes off
            self.motion: dict[str, dict] = {}        # rollo id -> {"from", "to", "start"}
            # trv id -> (when flatd hears back, target, whether the thermostat took it, the command's source)
            self.trv_pending: dict[str, tuple[float, float, bool, str]] = {}
            self.trv_ignore: set[str] = set()         # thermostats that won't take their next target
            self.last_packet = time.time()
            self.fail_next.clear()
            self.reset_alarm()

    # --- events ---------------------------------------------------------------------------------------------------

    def emit(self, event: dict) -> None:
        for listener in list(self.listeners):
            listener(event)

    def set_state(self, device_id: str, changes: dict, source: str) -> None:
        # Emitted under the lock, so a stream's snapshot (taken under it too) never misses an event or sees it twice.
        with self.lock:
            state = self.devices[device_id]["state"]
            state.update(changes)
            state["updated_at"] = now_iso()
            self.emit({"type": "state", "id": device_id, "state": dict(state), "source": source})

    def snapshot(self) -> dict:
        with self.lock:
            return {"type": "snapshot", "devices": json.loads(json.dumps(list(self.devices.values()))),
                    "modes": copy.deepcopy(list(self.modes.values())),
                    **({"motion_lights": copy.deepcopy(list(self.motion_lights.values()))} if self.renames else {}),
                    **({"alarm": copy.deepcopy(self.alarm)} if self.alarm_on() else {})}

    # --- renaming (contract v1.3) ------------------------------------------------------------------------------

    def rename(self, device_id: str, body) -> tuple[int, dict]:
        """PATCH /api/devices/{id}: flatd's rules (trimmed, NFC, 1 to 40 characters, no control characters; null or
        blank: the config's name again), and a `device` event when the shown name changed."""
        if not self.renames:
            return 405, {"error": "Method Not Allowed"}
        with self.lock:
            device = self.devices.get(device_id)
            if device is None:
                return 404, {"error": "Unknown device id"}
            if not isinstance(body, dict) or set(body) != {"label"}:
                return 400, {"error": 'Expected {"label": "<name>"} or {"label": null}'}
            label = body["label"]
            if label is not None and not isinstance(label, str):
                return 400, {"error": "label must be a string, or null for the configured name"}
            label = unicodedata.normalize("NFC", (label or "").strip())
            if len(label) > 40:
                return 400, {"error": "label must be at most 40 characters"}
            if any(unicodedata.category(c) in ("Cc", "Cs", "Zl", "Zp") for c in label):
                return 400, {"error": "label must not contain control characters or line breaks"}
            # The config's own name, compared as a rename keeps names (trimmed, NFC), is no own name: the config's
            # spelling is shown, as flatd does (a config may spell an accent decomposed).
            default = device["default_label"]
            if not label or label == unicodedata.normalize("NFC", default.strip()):
                label = default
            if label != device["label"]:
                device["label"] = label
                self.emit({"type": "device", "device": json.loads(json.dumps(device)), "source": "api"})
            return 200, json.loads(json.dumps(device))

    # --- commands -------------------------------------------------------------------------------------------------

    def command(self, device_id: str, body: dict, source: str) -> tuple[int, dict]:
        """Applies a POST /api/devices/{id} body; returns (status, answer)."""
        with self.lock:
            device = self.devices.get(device_id)
            if device is None:
                return 404, {"error": f"unknown device {device_id}"}
            if device_id in self.fail_next and "target_c" not in device["controls"]:
                self.fail_next.discard(device_id)
                return 504, {"error": f"{device['label']} did not answer"}
            if not device["state"].get("online", True):
                return 504, {"error": f"{device['label']} is offline"}
            if "target_c" in device["controls"]:
                return self.set_target(device, body, source)
            if not device["controls"]:
                return 400, {"error": "This device is read-only"}
            if "command" in device["controls"]:
                return self.rollo(device, body, source)
            if "brightness" in device["controls"]:
                return self.dim(device, body, source)
            if "on" in device["controls"]:
                return self.switch(device, body, source)
            return 400, {"error": "Device has no switch"}

    def switch(self, device: dict, body: dict, source: str) -> tuple[int, dict]:
        if set(body) - {"on", "for_s"} or not isinstance(body.get("on"), bool):
            return 400, {"error": 'body must be {"on": true|false} with an optional "for_s"'}
        on, for_s = body["on"], body.get("for_s")
        if for_s is not None and (not isinstance(for_s, (int, float)) or isinstance(for_s, bool) or for_s <= 0):
            return 400, {"error": "for_s must be a positive number of seconds"}
        if on and for_s:
            self.timers[device["id"]] = time.time() + for_s
            off_at = now_iso(self.timers[device["id"]])
        else:
            self.timers.pop(device["id"], None)
            off_at = None
        self.set_state(device["id"], {"on": on, "off_at": off_at, "power_w": 38.0 if on else 0.0}, source)
        return 200, json.loads(json.dumps(device))

    # --- dimmers and motion lights ---------------------------------------------------------------------------------

    def seed_motion_light(self, state: dict) -> None:
        self.devices["light:corridor"] = {
            "id": "light:corridor", "kind": "light", "label": "Corridor light", "default_label": "Corridor light",
            "room": "corridor", "driver": "fake", "controls": ["on", "brightness", "fade_s", "for_s"],
            "state": {**state, "brightness": None, "fade": None},
        }
        self.devices["motion:corridor"] = {
            "id": "motion:corridor", "kind": "motion", "label": "Corridor motion", "default_label": "Corridor motion",
            "room": "corridor", "driver": "fake", "controls": [],
            "state": {"online": True, "motion": False, "light_level": "dark", "battery": 18,
                      "rssi": -63, "last_seen": now_iso(), "errors": []},
        }
        light = {
            "id": "corridor", "label": "Corridor", "sensor": "motion:corridor", "light": "light:corridor",
            "timezone": "Europe/Berlin", "enabled": True, "manual_brightness": 60,
            "schedule": {"mode": "every_day", "plans": {"every_day": [
                {"name": "Evening", "from": "17:00", "to": "21:00", "motion": True,
                 "brightness": 10, "stay_on_s": 30, "only_when_dark": True},
                {"name": "Night", "from": "21:00", "to": "06:00", "motion": True,
                 "brightness": 1, "stay_on_s": 15, "only_when_dark": False},
            ]}},
            "revision": 4, "updated_at": now_iso(), "held_by": None, "error": None,
        }
        light["now"] = self.motion_now(light)
        self.motion_lights[light["id"]] = light

    @staticmethod
    def motion_now(light: dict) -> dict:
        local = dt.datetime.now(ZoneInfo(light["timezone"]))
        midnight = local.replace(hour=0, minute=0, second=0, microsecond=0)
        schedule = light["schedule"]
        days = PLAN_DAYS[schedule["mode"]]
        next_start = None
        for offset in range(-1, 8):
            date = midnight + dt.timedelta(days=offset)
            plan = days[date.weekday()]
            for index, phase in enumerate(schedule["plans"].get(plan, [])):
                start, end = clock_minute(phase["from"]), clock_minute(phase["to"])
                begins = date + dt.timedelta(minutes=start)
                ends = date + dt.timedelta(minutes=end + (DAY_MINUTES if end < start else 0))
                if begins <= local < ends:
                    return {"plan": plan, "phase": index, "until": now_iso(ends.timestamp())}
                if begins > local and (next_start is None or begins < next_start):
                    next_start = begins
        return {"plan": None, "phase": None, "until": now_iso(next_start.timestamp()) if next_start else None}

    def emit_motion_light(self, light: dict, source: str) -> None:
        self.emit({"type": "motion_light", "motion_light": copy.deepcopy(light), "source": source})

    def write_motion_settings(self, light: dict, changes: dict, source: str) -> None:
        light.update(changes)
        if "schedule" in changes:
            light["revision"] += 1
            light["error"] = None
        light["updated_at"] = now_iso()
        light["now"] = self.motion_now(light)
        self.emit_motion_light(light, source)

    def patch_motion_light(self, light_id: str, body) -> tuple[int, dict]:
        with self.lock:
            light = self.motion_lights.get(light_id)
            if not light:
                return 404, {"error": "unknown motion light"}
            try:
                body = validate_motion_patch(body)
                replacing = "schedule" in body
                if replacing and body["revision"] != light["revision"]:
                    return 409, {"error": "The schedule revision has changed", "motion_light": copy.deepcopy(light)}
                if light["error"] and not replacing:
                    raise InvalidMotionSettings("field", "Supply a valid schedule to repair the stored settings")
            except InvalidMotionSettings as exc:
                return 400, {"error": str(exc), "problems": [exc.problem]}

            changes = {key: value for key, value in body.items() if key != "revision"}
            if replacing or any(light[key] != value for key, value in changes.items()):
                self.write_motion_settings(light, changes, "api")
            return 200, copy.deepcopy(light)

    def dim(self, device: dict, body: dict, source: str) -> tuple[int, dict]:
        if set(body) - {"on", "brightness", "fade_s", "for_s"} or type(body.get("on")) is not bool:
            return 400, {"error": "Expected a dimmer command"}
        on = body["on"]
        brightness = body.get("brightness")
        fade_s, for_s = body.get("fade_s"), body.get("for_s")
        if "brightness" in body and (not on or type(brightness) is not int or not 1 <= brightness <= 100):
            return 400, {"error": "brightness must be 1 to 100 and needs on"}
        if "fade_s" in body and (type(fade_s) not in (int, float) or not 0.5 <= fade_s <= 60):
            return 400, {"error": "fade_s must be 0.5 to 60 seconds"}
        if "for_s" in body and (not on or type(for_s) not in (int, float) or not 0 < for_s <= 604800):
            return 400, {"error": "for_s must be above 0 and up to 604800 seconds and needs on"}

        device_id = device["id"]
        light = next((light for light in self.motion_lights.values() if light["light"] == device_id), None)
        if (light and source != "motion" and on and brightness is not None and for_s is None
                and not light["error"] and brightness != light["manual_brightness"]):
            self.write_motion_settings(light, {"manual_brightness": brightness}, source)
        moment = time.time()
        target = (brightness or (light["manual_brightness"] if light else 100)) if on else None
        self.timers.pop(device_id, None)
        self.fades.pop(device_id, None)
        off_at, fade = None, None
        if for_s:
            self.timers[device_id] = moment + for_s
            off_at = now_iso(self.timers[device_id])
        if fade_s:
            self.fades[device_id] = moment + fade_s
            fade = {"on": on, "brightness": target or 0, "ends_at": now_iso(self.fades[device_id])}
        self.set_state(device_id, {"on": on, "brightness": target, "off_at": off_at, "fade": fade,
                                   "power_w": 0.08 * (target or 0)}, source)
        if light:
            light["held_by"] = ("motion" if source == "motion" else "manual") if on else None
            self.emit_motion_light(light, source)
        return 200, copy.deepcopy(device)

    def fake_motion(self, on: bool) -> tuple[int, dict]:
        with self.lock:
            light = self.motion_lights.get("corridor")
            if light is None:
                return 404, {"error": "unknown motion light"}
            self.set_state(light["sensor"], {"motion": on, "last_seen": now_iso()}, "motion")
            light["now"] = self.motion_now(light)
            plan, index = light["now"]["plan"], light["now"]["phase"]
            phase = light["schedule"]["plans"][plan][index] if plan is not None else None
            device = self.devices[light["light"]]
            if on and light["enabled"] and phase and phase["motion"] and light["held_by"] != "manual":
                # Assume the fake corridor is dark.
                self.dim(device, {"on": True, "brightness": phase["brightness"], "fade_s": 0.5}, "motion")
            elif not on and light["held_by"] == "motion":
                stay_on = phase["stay_on_s"] if phase else 0
                body = {"on": True, "brightness": device["state"]["brightness"], "for_s": stay_on} if stay_on else {"on": False}
                self.dim(device, body, "motion")
            else:
                self.emit_motion_light(light, "motion")
            return 200, {"ok": True}

    def rollo(self, device: dict, body: dict, source: str) -> tuple[int, dict]:
        state = device["state"]
        if len(body) != 1:
            return 400, {"error": 'body must be {"command": …} or {"position": n}'}
        if "position" in body:
            target = body["position"]
            if not isinstance(target, (int, float)) or isinstance(target, bool) or not 0 <= target <= 100:
                return 400, {"error": "position must be 0 to 100"}
            target = round(target)
        else:
            command = body.get("command")
            if command == "up":
                target = 0
            elif command == "down":
                target = 100
            elif command == "favourite":
                if state.get("favourite") is None:
                    return 409, {"error": f"{device['label']} has no favourite spot"}
                target = state["favourite"]
            elif command == "stop":
                if device["id"] in self.motion:
                    self.motion.pop(device["id"])
                    self.set_state(device["id"], {"moving": None, "target": None}, source)
                return 200, json.loads(json.dumps(device))
            else:
                return 400, {"error": "command must be up, down, favourite or stop"}
        position = state.get("position") or 0
        if target == position:
            self.motion.pop(device["id"], None)
            self.set_state(device["id"], {"moving": None, "target": None}, source)
        else:
            self.motion[device["id"]] = {"from": position, "to": target, "start": time.time()}
            self.set_state(device["id"], {"moving": "down" if target > position else "up", "target": target}, source)
        return 200, json.loads(json.dumps(device))

    def set_mode(self, mode_id: str, active: bool) -> tuple[int, dict]:
        with self.lock:
            mode = self.modes.get(mode_id)
            if mode is None:
                return 404, {"error": f"unknown mode {mode_id}"}
            failed: dict[str, str] = {}
            fans = [i for i in mode["devices"] if self.devices[i]["kind"] == "fan"]
            blind = self.cooking_blind
            if active:
                steps = [(fan, {"on": True}) for fan in fans] + ([(blind, {"command": "up"})] if blind else [])
                if not mode["active"]:
                    mode["since"] = now_iso()
                mode["active"] = True
            elif mode["active"]:
                steps = [(fan, {"on": False}) for fan in fans] + ([(blind, {"command": "favourite"})] if blind else [])
                mode["active"] = False
                mode["since"] = None
            else:
                steps = []
            for device_id, body in steps:
                status, answer = self.command(device_id, body, f"mode:{mode_id}")
                if status != 200:
                    failed[device_id] = answer.get("error", str(status))
            answer = dict(mode)
            self.emit({"type": "mode", "mode": dict(mode), "source": "api"})
        return 200, {**answer, "failed": failed}

    def run_scene(self, scene_id: str) -> tuple[int, dict]:
        with self.lock:
            scene = self.scenes.get(scene_id)
            if scene is None:
                return 404, {"error": f"unknown scene {scene_id}"}
            if scene_id == "air_out":
                steps = [(i, {"on": True, "for_s": 1800} if self.devices[i]["kind"] == "fan" else {"command": "up"})
                         for i in scene["devices"]]
            elif scene_id == "sample_lamp":
                steps = [(i, {"on": True}) for i in scene["devices"]]
            else:
                steps = [(i, {"command": "down"}) for i in scene["devices"]]
            failed = {}
            for device_id, body in steps:
                status, answer = self.command(device_id, body, f"scene:{scene_id}")
                if status != 200:
                    failed[device_id] = answer.get("error", str(status))
            return 200, {**scene, "failed": failed}

    # --- climate: temperature sensors, a radiator thermostat, door contacts ----------------------------------------

    def seed_climate(self) -> None:
        """Made-up climate devices with every case the app shows: places online, one offline since a while, one with
        a low battery, a movable one; a thermostat; one door open, one closed (one with a low battery)."""
        seen = now_iso()
        long_ago = now_iso(time.time() - 2 * 3600 - 17 * 60)

        def ht(number, label, room, temp, humidity, battery=100, online=True, last=seen, movable=False):
            state = {"temp_c": temp, "humidity_pct": humidity, "battery": battery, "rssi": -61, "last_seen": last,
                     "counts_for_flat": room == "living" and not movable,
                     "errors": [], "online": online, "movable": movable, "room": room,
                     "room_since": now_iso(time.time() - 3 * 3600), "room_note": None, "updated_at": last}
            if movable:
                state["room_choices"] = ["living", "kitchen", "hall", "bath", "balcony"]
            return {"id": f"ht:sensor_{number}", "kind": "ht", "label": label, "default_label": label, "room": room,
                    "driver": "fake", "controls": [], "state": state}

        def contact(number, label, open_, battery=100, online=True):
            last = seen if online else long_ago
            return {"id": f"contact:door_{number}", "kind": "contact", "label": label, "default_label": label,
                    "room": "living", "driver": "fake", "controls": [],
                    "state": {"open": open_, "leaf": "open" if open_ else "closed", "tilt_deg": 0.4,
                              "illuminance_lux": 37, "battery": battery, "rssi": -70, "last_seen": last, "errors": [],
                              "online": online, "updated_at": last}}

        for device in (
            ht(1, "Desk", "living", 20.4, 48),
            ht(2, "Bed", "living", 19.8, 51, battery=14),
            ht(3, "Kitchen", "kitchen", 21.0, 55, online=False, last=long_ago),
            ht(4, "Mobile sensor", "bath", 22.6, 63, movable=True),
            ht(5, "Hall sensor", "hall", 23.3, 54),
            {"id": "trv:radiator_1", "kind": "trv", "label": "Radiator", "default_label": "Radiator", "room": "living",
             "driver": "fake", "controls": ["target_c"],
             "state": {"target_c": self.trv_target, "pending_target_c": None, "current_c": 38.5, "valve_pct": 40,
                       "target_min_c": 4, "target_max_c": 30, "target_step_c": 0.5,
                       "slider_min_c": 16, "slider_max_c": 26, "battery": 100, "rssi": -54,
                       "last_seen": seen, "errors": [], "online": True, "updated_at": seen}},
            contact(1, "Balcony door", True, online=not self.offline_contact),
            contact(2, "Front door", False, battery=12),
        ):
            self.devices[device["id"]] = device

    def set_target(self, device: dict, body, source: str) -> tuple[int, dict]:
        """POST {"target_c": n}: 200 at once with the target pending; the thermostat "reports" it `trv_confirm` s
        later (target_c, pending null, the valve opening to match). /fake/fail makes the next one 504 (not sent; a target
        still pending is cleared); /fake/ignore makes flatd give up on the next one instead."""
        target = body.get("target_c") if isinstance(body, dict) else None
        if (not isinstance(body, dict) or set(body) != {"target_c"} or isinstance(target, bool)
                or not isinstance(target, (int, float)) or not 4 <= target <= 30
                or abs(round(target * 10) - target * 10) > 1e-6):
            return 400, {"error": 'Expected {"target_c": n}, n from 4 to 30 in steps of 0.1'}
        if device["id"] in self.fail_next:
            self.fail_next.discard(device["id"])
            if device["state"].get("pending_target_c") is not None:
                # flatd: a replacement that cannot reach the gateway clears the earlier pending target.
                self.trv_pending.pop(device["id"], None)
                self.set_state(device["id"], {"pending_target_c": None}, source)
            return 504, {"error": f"{device['label']} did not answer"}
        takes = device["id"] not in self.trv_ignore
        self.trv_ignore.discard(device["id"])
        self.trv_pending[device["id"]] = (time.time() + self.trv_confirm, float(target), takes, source)
        self.set_state(device["id"], {"pending_target_c": float(target)}, source)
        return 200, json.loads(json.dumps(device))

    def place(self, device_id: str, body) -> tuple[int, dict]:
        """PATCH {"room": …} (an optional "note"): only a movable sensor, only one of its room_choices or null."""
        with self.lock:
            device = self.devices.get(device_id)
            if device is None:
                return 404, {"error": "Unknown device id"}
            state = device["state"]
            if "label" in body:
                return 400, {"error": "Send either label or room"}
            if not state.get("movable"):
                return 400, {"error": "This device's room comes from the config"}
            room = body.get("room")
            if room is not None and room not in state.get("room_choices", []):
                return 400, {"error": "room must be one of room_choices, or null"}
            note = body.get("note")
            device["room"] = room
            self.set_state(device_id, {"room": room, "room_since": now_iso(),
                                       "room_note": note.strip() if isinstance(note, str) and note.strip() else None},
                           "api")
            self.emit({"type": "device", "device": json.loads(json.dumps(device)), "source": "api"})
            return 200, json.loads(json.dumps(device))

    def climate_tick(self, moment: float) -> None:
        for device_id, (at, target, takes, source) in list(self.trv_pending.items()):
            if at <= moment and not takes:
                # flatd gives up: nothing pending any more, the target as the thermostat reports it.
                self.trv_pending.pop(device_id)
                self.set_state(device_id, {"pending_target_c": None}, source)
            elif at <= moment:
                self.trv_pending.pop(device_id)
                current = self.devices[device_id]["state"].get("current_c") or 20
                valve = 0 if target <= 4 else max(0, min(100, round((target - 18) * 20)))
                self.set_state(device_id, {"target_c": target, "pending_target_c": None, "valve_pct": valve,
                                           "current_c": current, "last_seen": now_iso()}, "api")
        # A packet a minute from everything online (the real sensors send one every 60 s).
        if moment - self.last_packet >= 60:
            self.last_packet = moment
            for device_id, device in self.devices.items():
                if device["kind"] in ("ht", "trv", "contact") and device["state"].get("online"):
                    self.set_state(device_id, {"last_seen": now_iso()}, "poll")

    # --- the alarm ------------------------------------------------------------------------

    ENTRY_DOOR = "contact:door_2"        # Front door: opening it while armed starts the entry grace
    INSTANT_DOOR = "contact:door_1"      # Balcony door: opening it while armed is an alarm at once
    ACTIVE = ("armed", "entry", "alarm")

    def alarm_on(self) -> bool:
        return self.has_alarm and self.custom is None and self.ENTRY_DOOR in self.devices

    def reset_alarm(self) -> None:
        self.alarm = {"state": "off", "since": now_iso(), "mode": None, "next": None, "armed_by": None,
                      "cause": None, "deadline": None,
                      "unwatched": [], "trouble": [], "entry_grace_s": self.entry_grace, "exit_after_close_s": 15,
                      "exit_timeout_s": 300, "report": self.report()}
        self.alarm_timer: tuple[str, float] | None = None
        self.alarm_history: list[dict] = []

    def report(self) -> dict:
        if self.report_ok:
            return {"ok": True, "last_ack_at": now_iso(), "queued": 0}
        return {"ok": False, "last_ack_at": None, "queued": 2, "reason": "No remote alerts"}

    def door_label(self, device_id: str) -> str:
        return self.devices[device_id]["label"]

    def alarm_change(self, state: str, timer: tuple[str, float] | None = None, **fields) -> None:
        """A transition: the new state and its fields, one `alarm` event (under the lock)."""
        with self.lock:
            self.alarm.update({"state": state, "since": now_iso()}, **fields)
            if state == "off":
                self.alarm.update({"cause": None, "unwatched": [], "trouble": [], "armed_by": None})
            if state not in self.ACTIVE:
                self.alarm["mode"] = None
            self.alarm["report"] = self.report()
            self.set_alarm_timer(timer)
            self.alarm_publish()

    def record_alarm(self, event: str, source: str, **details) -> None:
        at = now_iso()
        self.alarm_history.append({"id": "alarm", "at": at, "source": source,
                                   "state": {"event": event, "mode": "home", "at": at, **details}})

    def set_alarm_timer(self, timer: tuple[str, float] | None) -> None:
        self.alarm_timer = timer
        self.alarm["next"] = timer[0] if timer else None
        self.alarm["deadline"] = now_iso(timer[1]) if timer else None

    def alarm_publish(self) -> None:
        """The same state with changed coverage or trouble: one `alarm` event, `since` unchanged."""
        self.emit({"type": "alarm", "alarm": copy.deepcopy(self.alarm)})

    def unwatched(self, *contacts: str) -> list[dict]:
        """flatd's coverage: each alarm contact that is offline or open, as `{device, label, why}`."""
        found = []
        for device_id in contacts or (self.ENTRY_DOOR, self.INSTANT_DOOR):
            state = self.devices[device_id]["state"]
            if not state.get("online", True):
                found.append({"device": device_id, "label": self.door_label(device_id), "why": "offline"})
            elif state.get("open"):
                found.append({"device": device_id, "label": self.door_label(device_id), "why": "open"})
        return found

    def is_unwatched(self, device_id: str) -> bool:
        return any(item["device"] == device_id for item in self.alarm["unwatched"])

    def arm(self, body: dict) -> tuple[int, dict]:
        if (not isinstance(body, dict) or body.keys() - {"mode", "now", "accept_unwatched"}
                or any(type(body[key]) is not bool for key in ("now", "accept_unwatched") if key in body)):
            return 400, {"error": "Invalid arm request"}
        now = body.get("now", False)
        mode = body.get("mode", "away" if now else "leave")
        if mode not in ("leave", "away", "home") or (now and mode != "away"):
            return 400, {"error": "Invalid arm mode"}
        with self.lock:
            state = self.alarm["state"]
            if state == "exiting" and mode != "leave":
                unwatched = self.unwatched(self.ENTRY_DOOR) if mode == "home" else self.alarm["unwatched"]
                self.alarm_change("armed", mode=mode, armed_by="manual", unwatched=unwatched)
            elif state == "off":
                unwatched = self.unwatched(self.ENTRY_DOOR) if mode == "home" else self.unwatched()
                if unwatched and not body.get("accept_unwatched"):
                    return 409, {"error": "Some alarm contacts are unwatched", "unwatched": unwatched}
                if mode == "leave":
                    front_open = self.devices[self.ENTRY_DOOR]["state"].get("open")
                    timer = None if front_open else ("home", time.time() + 300)
                    self.alarm_change("exiting", timer, armed_by="manual", unwatched=unwatched)
                else:
                    self.alarm_change("armed", mode=mode, armed_by="manual", unwatched=unwatched)
            elif state == "armed" and self.alarm["mode"] == "home" and mode == "away":
                newly_unwatched = self.unwatched(self.INSTANT_DOOR)
                if newly_unwatched and not body.get("accept_unwatched"):
                    return 409, {"error": "Some alarm contacts are unwatched", "unwatched": newly_unwatched}
                self.alarm_change("armed", mode="away", armed_by="manual",
                                  unwatched=self.alarm["unwatched"] + newly_unwatched)
            return 200, copy.deepcopy(self.alarm)

    def disarm(self, body) -> tuple[int, dict]:
        """`{}` switches off from any state; `{"from": "exiting"}` (Cancel while arming) only while still arming,
        otherwise 409 with the alarm as it is now and nothing switched off."""
        if body not in ({}, {"from": "exiting"}):
            return 400, {"error": 'Expected {} or {"from": "exiting"}'}
        with self.lock:
            if body and self.alarm["state"] != "exiting":
                return 409, {"error": "The alarm is no longer arming", "alarm": copy.deepcopy(self.alarm)}
            if self.alarm["state"] != "off":
                self.alarm_change("off")
            return 200, copy.deepcopy(self.alarm)

    def alarm_door(self, device_id: str, opened: bool) -> None:
        """A door's rising edge (closed → open) or its closing, as flatd acts on them."""
        with self.lock:
            if not self.alarm_on() or device_id not in (self.ENTRY_DOOR, self.INSTANT_DOOR):
                return
            state = self.alarm["state"]
            if state == "exiting":
                if device_id == self.ENTRY_DOOR:
                    # Open: he is on his way out (armed 15 s after it closes); flatd lists it as open meanwhile.
                    self.set_alarm_timer(None if opened else ("away", time.time() + 15))
                unwatched = self.unwatched()
                if device_id == self.ENTRY_DOOR or unwatched != self.alarm["unwatched"]:
                    self.alarm["unwatched"] = unwatched
                    self.alarm_publish()
                return
            if state not in self.ACTIVE:
                return
            if self.alarm["mode"] == "home" and device_id == self.INSTANT_DOOR:
                if opened and state in ("armed", "entry"):
                    self.record_alarm("logged_open", "device", device=device_id)
                return
            if self.is_unwatched(device_id):
                # A contact accepted as unwatched: a closed reading brings its coverage back; opening it again
                # triggers nothing while it is unwatched.
                if not opened:
                    self.alarm["unwatched"] = [item for item in self.alarm["unwatched"] if item["device"] != device_id]
                    self.alarm_publish()
                return
            if not opened:
                return
            cause = {"device": device_id, "label": self.door_label(device_id), "at": now_iso()}
            if device_id == self.INSTANT_DOOR and state in ("armed", "entry"):
                self.alarm_change("alarm", cause=cause)
            elif device_id == self.ENTRY_DOOR and state == "armed":
                deadline = time.time() + self.entry_grace
                self.alarm_change("entry", ("alarm", deadline), cause=cause)

    def alarm_online(self, device_id: str, online: bool) -> None:
        with self.lock:
            if not self.alarm_on() or device_id not in (self.ENTRY_DOOR, self.INSTANT_DOOR):
                return
            state = self.alarm["state"]
            if state == "exiting":
                unwatched = self.unwatched()
                if unwatched != self.alarm["unwatched"]:
                    self.alarm["unwatched"] = unwatched
                    self.alarm_publish()
                return
            if state not in self.ACTIVE or (self.alarm["mode"] == "home" and device_id == self.INSTANT_DOOR):
                return
            before = copy.deepcopy((self.alarm["unwatched"], self.alarm["trouble"]))
            if self.is_unwatched(device_id):
                is_open = bool(self.devices[device_id]["state"].get("open"))
                if online and not is_open:
                    # Back with a closed reading: watched again.
                    self.alarm["unwatched"] = [i for i in self.alarm["unwatched"] if i["device"] != device_id]
                else:
                    why = "open" if online else "offline"
                    self.alarm["unwatched"] = [{**i, "why": why} if i["device"] == device_id else i
                                               for i in self.alarm["unwatched"]]
            elif online:
                self.alarm["trouble"] = [t for t in self.alarm["trouble"] if t["device"] != device_id]
            elif not any(t["device"] == device_id for t in self.alarm["trouble"]):
                self.alarm["trouble"].append({"device": device_id, "label": self.door_label(device_id),
                                              "since": now_iso()})
            if (self.alarm["unwatched"], self.alarm["trouble"]) != before:
                self.alarm_publish()

    def alarm_tick(self, moment: float) -> None:
        if self.alarm_timer and self.alarm_timer[1] <= moment:
            then, _ = self.alarm_timer
            if then == "alarm":
                self.alarm_change("alarm", cause=self.alarm.get("cause"))
            elif then == "away":
                self.alarm_change("armed", mode="away", armed_by="manual", unwatched=self.unwatched())
            else:
                self.record_alarm("exit_expired_home", "timer")
                self.alarm_change("armed", mode="home", armed_by="exit_timeout",
                                  unwatched=self.unwatched(self.ENTRY_DOOR))

    def expire_exit(self) -> tuple[int, dict]:
        with self.lock:
            if not self.alarm_on() or self.alarm["state"] != "exiting" or self.alarm_timer is None:
                return 409, {"error": "No exit timer running"}
            self.alarm_tick(self.alarm_timer[1])
            return 200, copy.deepcopy(self.alarm)

    def fake_alarm(self, query: dict) -> tuple[int, dict]:
        """/fake/alarm?state=…: the alarm straight in a state, for screenshots."""
        state = query.get("state")
        if state not in ("off", "exiting", "armed", "entry", "alarm"):
            return 400, {"error": "Expected state=off|exiting|armed|entry|alarm"}
        if not self.alarm_on():
            return 404, {"error": "no alarm (--no-alarm)"}
        with self.lock:
            mode = query.get("mode", "away") if state in self.ACTIVE else None
            armed_by = query.get("armed_by", "manual") if state != "off" else None
            leaving_next = query.get("next", "home")
            if mode not in (None, "away", "home") or armed_by not in (None, "manual", "exit_timeout"):
                return 400, {"error": "Invalid mode or armed_by"}
            if armed_by == "exit_timeout" and (state != "armed" or mode != "home"):
                return 400, {"error": "Exit expiry requires armed home"}
            if leaving_next not in ("home", "away", "none"):
                return 400, {"error": "Expected next=home|away|none"}
            fields = {"mode": mode, "armed_by": armed_by, "cause": None}
            timer = None
            example = self.ENTRY_DOOR if mode == "home" else self.INSTANT_DOOR
            fields["unwatched"] = ([{"device": example, "label": self.door_label(example), "why": "open"}]
                                   if query.get("unwatched") == "1" else [])
            if state in ("entry", "alarm"):
                fields["cause"] = {"device": self.ENTRY_DOOR, "label": self.door_label(self.ENTRY_DOOR),
                                   "at": now_iso()}
                if query.get("late") == "1":
                    # The door's opening reached flatd late (its frame came out of order, after arming): a real
                    # opening, `at` the time the door opened.
                    fields["cause"].update(at=now_iso(time.time() - 90), note="late report")
            if state == "entry":
                deadline = time.time() + float(query.get("grace", self.entry_grace))
                timer = ("alarm", deadline)
            if state == "exiting" and leaving_next != "none":
                timer = (leaving_next, time.time() + (300 if leaving_next == "home" else 15))
            fields["trouble"] = ([{"device": self.ENTRY_DOOR, "label": self.door_label(self.ENTRY_DOOR),
                                   "since": now_iso()}] if query.get("trouble") == "1" else [])
            report = query.get("report")
            if report in ("0", "1"):
                self.report_ok = report == "1"
            self.alarm_change(state, timer, **fields)
            return 200, copy.deepcopy(self.alarm)

    # --- time passing ---------------------------------------------------------------------------------------------

    def tick(self) -> None:
        """Timers run out, blinds move one step (called every second)."""
        with self.lock:
            moment = time.time()
            for device_id, at in list(self.timers.items()):
                if at <= moment:
                    self.timers.pop(device_id)
                    device = self.devices[device_id]
                    if "brightness" in device["controls"]:
                        self.dim(device, {"on": False}, "timer")
                    else:
                        self.set_state(device_id, {"on": False, "off_at": None, "power_w": 0.0}, "timer")
            for device_id, at in list(self.fades.items()):
                if at <= moment:
                    self.fades.pop(device_id)
                    self.set_state(device_id, {"fade": None}, "device")
            for light in self.motion_lights.values():
                now = self.motion_now(light)
                if now != light["now"]:
                    light["now"] = now
                    self.emit_motion_light(light, "schedule")
            self.climate_tick(moment)
            self.alarm_tick(moment)
            for device_id, move in list(self.motion.items()):
                distance = move["to"] - move["from"]
                travelled = (moment - move["start"]) / self.travel * 100
                if travelled >= abs(distance):
                    self.motion.pop(device_id)
                    self.set_state(device_id, {"position": move["to"], "moving": None, "target": None}, "device")
                else:
                    position = round(move["from"] + travelled * (1 if distance > 0 else -1))
                    self.set_state(device_id, {"position": position}, "device")


class WebSocket:
    """One event stream: RFC 6455 framing, text out, pings answered, closes read."""

    def __init__(self, sock: socket.socket):
        self.sock = sock
        self.lock = threading.Lock()
        self.open = True
        # A client that stops reading is dropped after 2 s instead of holding every broadcast (and the flat's lock).
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, struct.pack("ll", 2, 0))

    def send_text(self, text: str) -> None:
        self.send_frame(0x1, text.encode())

    def send_frame(self, opcode: int, payload: bytes) -> None:
        header = bytes([0x80 | opcode])
        length = len(payload)
        if length < 126:
            header += bytes([length])
        elif length < 65536:
            header += bytes([126]) + struct.pack(">H", length)
        else:
            header += bytes([127]) + struct.pack(">Q", length)
        with self.lock:
            if not self.open:
                return
            try:
                self.sock.sendall(header + payload)
            except OSError:
                self.open = False

    def close(self, code: int = 1000) -> None:
        self.send_frame(0x8, struct.pack(">H", code))
        self.open = False
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

    def read_forever(self) -> None:
        try:
            while self.open:
                head = self._read(2)
                opcode, length = head[0] & 0x0F, head[1] & 0x7F
                if length == 126:
                    length = struct.unpack(">H", self._read(2))[0]
                elif length == 127:
                    length = struct.unpack(">Q", self._read(8))[0]
                mask = self._read(4) if head[1] & 0x80 else b"\0\0\0\0"
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(self._read(length)))
                if opcode == 0x8:
                    self.close()
                elif opcode == 0x9:
                    self.send_frame(0xA, payload)
        except (OSError, ConnectionError):
            pass
        self.open = False

    def _read(self, count: int) -> bytes:
        data = b""
        while len(data) < count:
            # A TLS socket must not be read and written at once from two threads: wait until there is something to
            # read, then read under the lock the writers use.
            if not self.sock.pending() and not select.select([self.sock], [], [], 1.0)[0]:
                if not self.open:
                    raise ConnectionError("closed")
                continue
            with self.lock:
                chunk = self.sock.recv(count - len(data))
            if not chunk:
                raise ConnectionError("closed")
            data += chunk
        return data


class FakeTurnOff:
    """B447 over the fake's HTTPS listeners. It uses only the fake certificate and simulator keys."""

    path = "/api/alarm/turn-off"
    states = {"exiting": 1, "armed": 2, "entry": 3, "alarm": 4}

    def __init__(self, flat: Flat, identity_key: Path):
        self.flat = flat
        self.identity_key = identity_key
        self.spki = subprocess.run(
            ["openssl", "pkey", "-in", str(identity_key), "-pubout", "-outform", "DER"],
            check=True, capture_output=True,
        ).stdout
        self.digest = hashlib.sha256(self.spki).digest()
        self.generation = 0
        self.key = None
        self.grant = None
        self.nonces = {}
        self.presence = FakePresence(self)

    @staticmethod
    def micros(value: str) -> int:
        moment = dt.datetime.fromisoformat(value)
        delta = moment - dt.datetime(1970, 1, 1, tzinfo=dt.timezone.utc)
        return (delta.days * 86400 + delta.seconds) * 1_000_000 + delta.microseconds

    @staticmethod
    def raw_signature(der: bytes) -> bytes:
        # openssl generated this P-256 DER sequence of two short, positive INTEGERs.
        end_r = 4 + der[3]
        return der[4:end_r][-32:].rjust(32, b"\x00") + der[end_r + 2:][-32:].rjust(32, b"\x00")

    def verify(self, spki: bytes, raw: bytes, message: bytes) -> bool:
        if len(raw) != 64:
            return False

        def integer(part):
            part = part.lstrip(b"\x00") or b"\x00"
            if part[0] & 0x80:
                part = b"\x00" + part
            return bytes((2, len(part))) + part

        parts = integer(raw[:32]) + integer(raw[32:])
        with tempfile.TemporaryDirectory(dir=self.identity_key.parent) as tmp:
            public = Path(tmp) / "public.der"
            signature = Path(tmp) / "signature.der"
            public.write_bytes(spki)
            signature.write_bytes(bytes((0x30, len(parts))) + parts)
            return subprocess.run(
                ["openssl", "dgst", "-sha256", "-keyform", "DER", "-verify", str(public),
                 "-signature", str(signature)],
                input=message, capture_output=True,
            ).returncode == 0

    def status(self) -> dict:
        return {"enrolled": self.key is not None, "key_id": self.key[0].hex() if self.key else None,
                "generation": self.generation}

    def issue_grant(self) -> tuple[int, dict]:
        # Skip Y and Z as well so the code can be typed on either simulator keyboard.
        code = "".join(secrets.choice("ABCDEFGHJKLMNPQRSTUVWX23456789") for _ in range(8))
        self.grant = (code, time.monotonic() + 600, 0)
        return 200, {"code": code}

    def revoke(self) -> tuple[int, dict]:
        self.key = None
        self.grant = None
        self.generation += 1
        return 200, self.status()

    def enrol(self, body: dict) -> tuple[int, dict]:
        code = body.get("code")
        if not self.grant or time.monotonic() >= self.grant[1] or code != self.grant[0]:
            if self.grant:
                expected, until, tries = self.grant
                self.grant = (expected, until, tries + 1) if tries < 4 else None
            return 401, {"error": "Wrong or expired grant code"}
        try:
            spki = base64.b64decode(body["spki"], validate=True)
            signature = base64.b64decode(body["proof"], validate=True)
            if set(body) != {"code", "spki", "name", "proof"} or not body["name"]:
                raise ValueError
        except (ValueError, KeyError, TypeError):
            return 400, {"error": "Invalid turn-off enrolment"}
        key_id = hashlib.sha256(spki).digest()[:8]
        signed = b"flat-turn-off-enrol-v1" + self.digest + key_id + code.encode("ascii")
        if not self.verify(spki, signature, signed):
            return 401, {"error": "Invalid enrolment proof"}
        self.grant = None
        self.key = (key_id, spki)
        self.generation += 1
        return 200, self.status()

    def challenge(self, remote: bool) -> tuple[int, dict]:
        now = time.time()
        self.flat.alarm_tick(now)
        alarm = self.flat.alarm
        state = self.states.get(alarm["state"])
        if state is None:
            return 409, {"error": "The alarm is off", "alarm": copy.deepcopy(alarm)}
        expires = self.micros(now_iso(now + 60))
        if alarm["state"] == "entry" and alarm.get("deadline"):
            expires = min(expires, self.micros(alarm["deadline"]))
        since = self.micros(alarm["since"])
        nonce = secrets.token_bytes(32)
        fields = struct.pack(">32sBQIQ", nonce, state, since, self.generation, expires)
        der = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", str(self.identity_key)],
            input=b"flat-turn-off-challenge-v1" + fields, check=True, capture_output=True,
        ).stdout
        self.nonces = {key: value for key, value in self.nonces.items() if value[4] > now * 1_000_000}
        same_listener = [key for key, value in self.nonces.items() if value[5] == remote]
        if len(same_listener) >= 2:
            del self.nonces[same_listener[0]]
        self.nonces[nonce[:8]] = (nonce, state, since, self.generation, expires, remote)
        wire = b"\x01" + fields + self.raw_signature(der)
        return 200, {"challenge": base64.urlsafe_b64encode(wire).rstrip(b"=").decode("ascii"),
                     "flatd_spki": base64.b64encode(self.spki).decode("ascii"), "alarm": copy.deepcopy(alarm)}

    def turn_off(self, body: dict) -> tuple[int, dict]:
        refused = 401, {"error": "not verified"}
        try:
            encoded = body["response"]
            wire = base64.b64decode(encoded + "==", altchars=b"-_", validate=True)
        except (TypeError, KeyError, ValueError):
            return refused
        if len(wire) != 82:
            return refused
        now = time.time()
        self.flat.alarm_tick(now)
        record = self.nonces.pop(wire[10:18], None)
        if record is None or wire[:2] != b"\x01\x01" or not self.key or self.key[0] != wire[2:10]:
            return refused
        nonce, state, since, generation, expires, _ = record
        signed = b"flat-turn-off-v1\x01" + self.digest + self.key[0] + struct.pack(">I32sBQ", generation, nonce,
                                                                                state, since)
        if now * 1_000_000 >= expires or not self.verify(self.key[1], wire[18:], signed):
            return refused
        alarm = self.flat.alarm
        if (generation != self.generation or self.states.get(alarm["state"]) != state
                or self.micros(alarm["since"]) != since):
            return 409, {"error": "The alarm or turn-off key has changed", "alarm": copy.deepcopy(alarm)}
        self.flat.alarm_change("off")
        return 200, copy.deepcopy(alarm)


class FakePresence:
    """B453. The home and remote listeners share this state under flat.lock."""

    invalid = (403, {"error": "setup code invalid"})
    home_required = (403, {"error": "Home route required"})
    header = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d03010703420004")

    def __init__(self, identity: FakeTurnOff):
        self.identity = identity
        self.entries = {}
        self.grant = None
        self.reason = None
        self.since = now_iso()

    def issue_grant(self):
        code = "".join(secrets.choice("23456789ABCDEFGHJKLMNPQRSTUVWXYZ") for _ in range(8))
        self.grant = (code, time.monotonic() + 600, 0)
        return 200, {"code": code, "expires_at": now_iso(time.time() + 600)}

    def wrong_try(self):
        code, until, tries = self.grant
        self.grant = (code, until, tries + 1) if tries < 4 else None
        return self.invalid

    def enrol(self, body):
        if (not isinstance(body, dict) or set(body) != {"code", "spki", "name", "proof"}
                or not all(isinstance(value, str) for value in body.values())
                or len(body["code"]) != 8 or not body["code"].isascii()
                or len(body["spki"]) > 256 or len(body["proof"]) > 128
                or not 1 <= len(body["name"]) <= 64 or not body["name"].isprintable()
                or not self.grant or time.monotonic() >= self.grant[1]):
            return self.invalid
        if not secrets.compare_digest(body["code"], self.grant[0]):
            return self.wrong_try()
        try:
            spki = base64.b64decode(body["spki"], validate=True)
        except ValueError:
            return self.invalid
        if len(spki) != 91 or not spki.startswith(self.header):
            return self.invalid
        # Load the point and require canonical P-256 DER before charging a proof attempt.
        public = subprocess.run(
            ["openssl", "pkey", "-pubin", "-inform", "DER", "-outform", "DER"],
            input=spki, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        if public.returncode or public.stdout != spki:
            return self.invalid
        proof = body["proof"]
        if not re.fullmatch(r"[a-zA-Z0-9_-]{86}", proof):
            return self.wrong_try()
        raw = base64.urlsafe_b64decode(proof + "==")
        key_id = hashlib.sha256(spki).digest()[:8]
        signed = b"flat-presence-enrol-v1" + self.identity.digest + key_id + body["code"].encode("ascii")
        if (base64.urlsafe_b64encode(raw).decode().rstrip("=") != proof
                or not self.identity.verify(spki, raw, signed)):
            return self.wrong_try()
        if spki == self.identity.spki or (self.identity.key and self.identity.key[1] == spki):
            return 409, {"error": "key already used"}
        identifier = key_id.hex()
        if identifier in self.entries:
            return 409, {"error": "already enrolled", "key_id": identifier}
        if len(self.entries) >= 32:
            return 409, {"error": "registry full"}
        self.entries[identifier] = {"id": identifier, "label": body["name"], "state": "not here", "since": now_iso()}
        self.grant = None
        return 201, {"key_id": identifier, "flatd_spki": self.spki(), "label": body["name"]}

    def spki(self):
        return base64.b64encode(self.identity.spki).decode()

    def status(self):
        return {"board": {"status": "unknown" if self.reason else "healthy", "reason": self.reason,
                          "since": self.since},
                "keys": [dict(key, state="unknown") if self.reason else dict(key) for key in self.entries.values()],
                "bad_frames": 0, "dropped_frames": 0, "flatd_spki": self.spki()}

    def change(self, query):
        state = query.get("state", [""])[0]
        identifier = query.get("id", [next(iter(self.entries), None)])[0]
        if identifier not in self.entries or state not in ("here", "not here", "unknown", "missing"):
            return 400, {"error": "bad key or state"}
        self.reason = "no board" if state == "unknown" else None
        self.since = now_iso()
        if state == "missing":
            del self.entries[identifier]
        elif not self.reason:
            self.entries[identifier].update(state=state, since=self.since)
        return 200, self.status()


def make_handler(flat: Flat, key: str, latency: float, viewer_file: Path | None, remote: dict, arrival,
                 remote_listener: bool = False, turn_off: FakeTurnOff | None = None):
    sockets: list[WebSocket] = []

    def broadcast(event: dict) -> None:
        text = json.dumps(event)
        for ws in list(sockets):
            if ws.open:
                ws.send_text(text)
            else:
                sockets.remove(ws)

    flat.listeners.append(broadcast)

    class Handler(BaseHTTPRequestHandler):
        server_version = "fake-flatd/1.3"
        protocol_version = "HTTP/1.1"

        def parse_request(self):
            parsed = super().parse_request()
            if parsed:
                arrival("request", method=self.command, path=urlparse(self.path).path,
                        authorized="Authorization" in self.headers)
            return parsed

        def log_message(self, format, *args):       # one short line per request
            sys.stderr.write("fake-flatd: %s %s\n" % (self.command, self.path.split("?")[0]))

        def answer(self, status: int, body, content_type="application/json", extra=None) -> None:
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Cache-Control", "no-store")
            for name, value in (extra or {}).items():
                self.send_header(name, value)
            self.end_headers()
            self.wfile.write(data)

        def authorized(self, query: dict) -> bool:
            header = self.headers.get("Authorization", "")
            if header == f"Bearer {key}":
                return True
            # Only the event stream takes the key in the URL (contract v1.1).
            return urlparse(self.path).path == "/api/events" and query.get("token", [""])[0] == key

        def refuse(self) -> None:
            self.answer(401, {"error": "missing or wrong token"}, extra={"WWW-Authenticate": "Bearer"})

        def body(self):
            length = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(length) if length else b""
            if not raw:
                return {}
            try:
                return json.loads(raw)
            except json.JSONDecodeError:
                return None

        def do_OPTIONS(self):
            self.answer(204, b"", extra={"Access-Control-Allow-Methods": "GET, POST, PATCH, OPTIONS",
                                         "Access-Control-Allow-Headers": "Authorization, Content-Type"})

        def do_GET(self):
            url = urlparse(self.path)
            query = parse_qs(url.query)
            with flat.lock:
                flat.requests_seen += 1
                seen = flat.requests_seen
            if url.path == "/fake/requests" and self.authorized(query):
                # How many requests (this one included) got past the TLS handshake since the start: a client that
                # refused this identity must not have added any (ArestiaTests, LiveFlatdTests).
                return self.answer(200, {"requests": seen})
            if url.path == "/api/health":
                version = ("1.11.0" if flat.alarm_on() else "1.10.0") if flat.tiles else "1.9.0" if flat.renames else "1.2.0"
                return self.answer(200, {"ok": True, "version": f"{version}-fake"})
            if not self.authorized(query):
                return self.refuse()
            if turn_off and url.path == "/api/presence":
                if remote_listener:
                    return self.answer(*FakePresence.home_required)
                with flat.lock:
                    status = turn_off.presence.status()
                return self.answer(200, status)
            if url.path == "/api/remote" and flat.renames:
                return self.answer(200, remote)
            if url.path == "/api/devices":
                return self.answer(200, {"devices": flat.snapshot()["devices"]})
            if url.path.startswith("/api/devices/"):
                device = flat.devices.get(unquote(url.path[len("/api/devices/"):]))
                return self.answer(200, device) if device else self.answer(404, {"error": "unknown device"})
            if url.path == "/api/motion-lights" and flat.renames:
                return self.answer(200, {"motion_lights": flat.snapshot()["motion_lights"]})
            if url.path.startswith("/api/motion-lights/"):
                light_id = unquote(url.path[len("/api/motion-lights/"):])
                with flat.lock:
                    light = copy.deepcopy(flat.motion_lights.get(light_id))
                return self.answer(200, light) if light else self.answer(404, {"error": "unknown motion light"})
            if url.path == "/fake/motion":
                return self.fake(url.path, {key: values[0] for key, values in query.items()})
            if turn_off and flat.alarm_on() and url.path == turn_off.path + "/key":
                with flat.lock:
                    return self.answer(200, turn_off.status())
            if url.path == "/api/alarm":
                with flat.lock:
                    return (self.answer(200, copy.deepcopy(flat.alarm)) if flat.alarm_on()
                            else self.answer(404, {"error": "no alarm configured"}))
            if url.path == "/api/modes":
                return self.answer(200, {"modes": flat.snapshot()["modes"]})
            if url.path == "/api/scenes":
                return self.answer(200, {"scenes": list(flat.scenes.values())})
            if url.path == "/api/history":
                with flat.lock:
                    events = flat.alarm_history[-100:][::-1]
                return self.answer(200, {"events": events})
            if url.path == "/viewer":
                # Only the header carries the key here (contract v1.1), as for every other endpoint but the events.
                try:
                    viewer = viewer_file.read_bytes() if viewer_file is not None else VIEWER.encode()
                except FileNotFoundError:
                    return self.answer(404, {"error": "no viewer configured"})
                etag = '"' + hashlib.sha256(viewer).hexdigest()[:16] + '"'
                matches = [tag.strip().removeprefix("W/")
                           for tag in self.headers.get("If-None-Match", "").split(",")]
                if etag in matches or "*" in matches:
                    self.send_response(304)
                    self.send_header("ETag", etag)
                    self.send_header("Cache-Control", "no-store")
                    return self.end_headers()
                return self.answer(200, viewer, "text/html; charset=utf-8", extra={"ETag": etag})
            if url.path == "/api/events":
                return self.events()
            self.answer(404, {"error": "not found"})

        def do_POST(self):
            url = urlparse(self.path)
            query = parse_qs(url.query)
            with flat.lock:
                flat.requests_seen += 1
            if not self.authorized(query):
                return self.refuse()
            body = self.body()
            if turn_off and url.path in ("/api/presence/key", "/fake/presence-grant", "/fake/presence"):
                if remote_listener:
                    return self.answer(*FakePresence.home_required)
                with flat.lock:
                    if url.path == "/api/presence/key":
                        reply = turn_off.presence.enrol(body)
                    elif self.server.server_address[0] != "127.0.0.1" or self.client_address[0] != "127.0.0.1":
                        reply = FakePresence.home_required
                    elif url.path == "/fake/presence-grant":
                        reply = turn_off.presence.issue_grant()
                    else:
                        reply = turn_off.presence.change(query)
                return self.answer(*reply)
            if body is None or not isinstance(body, dict):
                return self.answer(400, {"error": "body must be a JSON object"})
            if latency:
                time.sleep(latency)
            if url.path.startswith("/api/devices/"):
                return self.answer(*flat.command(unquote(url.path[len("/api/devices/"):]), body, "api"))
            if url.path.startswith("/api/modes/"):
                active = body.get("active")
                if not isinstance(active, bool):
                    return self.answer(400, {"error": 'body must be {"active": true|false}'})
                return self.answer(*flat.set_mode(unquote(url.path[len("/api/modes/"):]), active))
            if url.path.startswith("/api/scenes/"):
                return self.answer(*flat.run_scene(unquote(url.path[len("/api/scenes/"):])))
            if turn_off and flat.alarm_on():
                with flat.lock:
                    if url.path == turn_off.path + "/challenge":
                        return self.answer(*turn_off.challenge(remote_listener)) if not body else self.answer(400, {"error": "Expected {}"})
                    if url.path == turn_off.path:
                        return self.answer(*turn_off.turn_off(body))
                    if url.path == turn_off.path + "/key":
                        if remote_listener:
                            return self.answer(403, {"error": "Home route required"})
                        return self.answer(*turn_off.enrol(body))
                    if self.client_address[0] == "127.0.0.1" and not remote_listener:
                        if url.path == "/fake/turn-off-grant":
                            return self.answer(*turn_off.issue_grant())
                        if url.path == "/fake/turn-off-revoke":
                            return self.answer(*turn_off.revoke())
            if url.path in ("/api/alarm/arm", "/api/alarm/disarm"):
                if not flat.alarm_on():
                    return self.answer(404, {"error": "no alarm configured"})
                if url.path == "/api/alarm/arm":
                    return self.answer(*flat.arm(body))
                if remote_listener:
                    # The remote listener's proxy refuses it (design 423, decision 5).
                    return self.answer(403, {"error": "Switching the alarm off works only on the home network"})
                sys.stderr.write(f"fake-flatd: disarm {json.dumps(body)} from "
                                 f"{self.headers.get('X-Flatd-Client') or 'api'}\n")
                return self.answer(*flat.disarm(body))
            if url.path.startswith("/fake/"):
                return self.fake(url.path, {k: v[0] for k, v in query.items()})
            self.answer(404, {"error": "not found"})

        def do_PATCH(self):
            url = urlparse(self.path)
            with flat.lock:
                flat.requests_seen += 1
            if not self.authorized(parse_qs(url.query)):
                return self.refuse()
            body = self.body()
            if url.path.startswith("/api/motion-lights/"):
                if latency:
                    time.sleep(latency)
                return self.answer(*flat.patch_motion_light(unquote(url.path[len("/api/motion-lights/"):]), body))
            if body is None:
                return self.answer(400, {"error": "The body must be JSON"})
            if latency:
                time.sleep(latency)
            if url.path.startswith("/api/devices/"):
                device_id = unquote(url.path[len("/api/devices/"):])
                if isinstance(body, dict) and "room" in body:
                    return self.answer(*flat.place(device_id, body))
                return self.answer(*flat.rename(device_id, body))
            self.answer(405, {"error": "Method Not Allowed"})

        def fake(self, path: str, query: dict):
            device_id = query.get("id", "")
            if path == "/fake/reset":
                with flat.lock:                  # the fresh snapshot before any newer event
                    flat.reset()
                    broadcast(flat.snapshot())
            elif path == "/fake/drop":
                for ws in list(sockets):
                    ws.close(1013)
            elif path == "/fake/alarm":
                return self.answer(*flat.fake_alarm(query))
            elif path == "/fake/alarm-expire":
                return self.answer(*flat.expire_exit())
            elif path == "/fake/door-open":
                with flat.lock:
                    door = flat.ENTRY_DOOR
                    if door not in flat.devices:
                        return self.answer(404, {"error": "no front door"})
                    flat.set_state(door, {"open": True, "leaf": "open", "tilt_deg": 0.4, "last_seen": now_iso()},
                                   "device")
                    flat.alarm_door(door, True)
            elif path == "/fake/motion":
                if query.get("on") not in ("0", "1"):
                    return self.answer(400, {"error": "Expected on=1 or on=0"})
                return self.answer(*flat.fake_motion(query["on"] == "1"))
            elif device_id not in flat.devices:
                return self.answer(404, {"error": "unknown device"})
            elif path == "/fake/press":
                with flat.lock:
                    flat.rollo(flat.devices[device_id], {"command": query.get("command", "up")}, "device")
            elif path == "/fake/switch":
                with flat.lock:
                    device = flat.devices[device_id]
                    body = {"on": query.get("on") == "1"}
                    if "brightness" in device["controls"]:
                        flat.dim(device, body, "device")
                    else:
                        flat.switch(device, body, "device")
            elif path == "/fake/online":
                with flat.lock:
                    flat.set_state(device_id, {"online": query.get("online") == "1"}, "poll")
                    flat.alarm_online(device_id, query.get("online") == "1")
            elif path == "/fake/fail":
                flat.fail_next.add(device_id)
            elif path == "/fake/ignore":
                with flat.lock:
                    flat.trv_ignore.add(device_id)
            elif path == "/fake/door":
                leaf = query.get("leaf")
                if leaf not in ("closed", "tilted", "open"):
                    return self.answer(400, {"error": "Expected leaf=closed|tilted|open"})
                with flat.lock:
                    was_open = bool(flat.devices[device_id]["state"].get("open"))
                    flat.set_state(device_id, {"open": leaf != "closed", "leaf": leaf,
                                               "tilt_deg": 11.8 if leaf == "tilted" else 0.4, "last_seen": now_iso()},
                                   "device")
                    if was_open != (leaf != "closed"):
                        flat.alarm_door(device_id, leaf != "closed")
            elif path == "/fake/pending":
                # A target on its way that the thermostat never reports (until another target or a reset).
                with flat.lock:
                    flat.trv_pending.pop(device_id, None)
                    flat.set_state(device_id, {"pending_target_c": float(query.get("target", "22"))}, "mcp")
            else:
                return self.answer(404, {"error": "unknown hook"})
            self.answer(200, {"ok": True})

        def events(self):
            key_header = self.headers.get("Sec-WebSocket-Key")
            if self.headers.get("Upgrade", "").lower() != "websocket" or not key_header:
                return self.answer(400, {"error": "a WebSocket is expected here"})
            accept = base64.b64encode(hashlib.sha1((key_header + WS_GUID).encode()).digest()).decode()
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accept)
            self.end_headers()
            self.wfile.flush()
            ws = WebSocket(self.connection)
            with flat.lock:                      # no event between the snapshot and joining the broadcast
                ws.send_text(json.dumps(flat.snapshot()))
                sockets.append(ws)
            ws.read_forever()
            self.close_connection = True

    return Handler


# The stand-in 3D page: the bridge of the viewer's BRIDGE.md v1 with plain tiles instead of the flat (the real page is
# private and only flatd serves it). Taps send requests to the app; the app's messages show as they arrive.
VIEWER = r"""<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>fake flatd viewer</title>
<style>
:root{--bg:#050507;--ink:#f6f7fb;--muted:#8a909c;--card:#14161c;--edge:#2a2d35;--accent:#ff9a62}
html.light{--bg:#ecedf2;--ink:#0a0c12;--muted:#5d6472;--card:#fff;--edge:#d8dbe2;--accent:#a8481a}
*{box-sizing:border-box}html,body{margin:0;background:transparent;color:var(--ink);font:15px -apple-system,system-ui}
html.evening{background:#101526;--ink:#f6f7fb;--muted:#aeb5c2;--card:#14161c;--edge:#33394a}
main{padding:calc(env(safe-area-inset-top) + 18px) 18px calc(env(safe-area-inset-bottom) + var(--bars,0px) + 18px)}
h1{font-size:13px;letter-spacing:.12em;text-transform:uppercase;color:var(--muted);margin:0 0 14px}
#line{color:var(--muted);font-size:13px;margin-bottom:14px;min-height:18px}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:12px}
.tile{background:var(--card);border:1px solid var(--edge);border-radius:16px;padding:14px;min-height:96px}
.tile.on{border-color:var(--accent)}.tile.busy{opacity:.55}
.name{font-weight:600}.state{color:var(--muted);font-size:13px;margin-top:4px}
.win{height:44px;border:1px solid var(--edge);border-radius:6px;margin-top:10px;position:relative;overflow:hidden}
.fabric{position:absolute;left:0;right:0;top:0;background:var(--muted);opacity:.6}
.row{display:flex;gap:6px;margin-top:10px}button{flex:1;font:inherit;padding:8px 0;border-radius:10px;
border:1px solid var(--edge);background:transparent;color:var(--ink)}
#mode{display:none;margin-bottom:14px}#mode.show{display:flex;gap:10px;align-items:center}
#mode span{flex:1;color:var(--accent);font-weight:600}
</style></head><body><main>
<h1>Stand-in flat</h1><div id="line"></div>
<div class="row"><code id="prefs">No saved preferences</code><button id="changePrefs">Change preferences</button></div>
<div class="row"><button id="previewEvening" aria-pressed="false">Preview Evening</button></div>
<div id="mode"><span id="modeText">Cooking</span><button id="endMode" style="flex:0 0 90px">End</button></div>
<div class="grid" id="grid"></div></main>
<script>
const host = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.flat3d;
const devices = new Map(), modes = new Map(), busy = new Set();
let reqs = 0, prefs, evening = false;
function post(m){ m.v = 1; if (host) host.postMessage(m); }
function showPrefs(){ document.getElementById('prefs').textContent = prefs ? JSON.stringify(prefs) : 'No saved preferences'; }
document.getElementById('changePrefs').onclick = () => {
  prefs = {...prefs, light: prefs?.light === 'day' ? 'live' : 'day'};
  showPrefs();
  post({type:'prefs', prefs});
};
document.getElementById('previewEvening').onclick = (event) => {
  evening = !evening;
  document.documentElement.classList.toggle('evening', evening);
  event.currentTarget.setAttribute('aria-pressed', evening);
  post({type:'view', room:null, ...(evening ? {look:'evening'} : {})});
};
function request(id, body){ const reqId = 'r' + (++reqs); busy.add(id); render(); post({type:'request', reqId, id, body}); pending[reqId] = id; }
const pending = {};
function render(){
  const grid = document.getElementById('grid'); grid.innerHTML = '';
  for (const d of devices.values()){
    const t = document.createElement('div'); const s = d.state || {};
    t.className = 'tile' + (s.on ? ' on' : '') + (busy.has(d.id) ? ' busy' : ''); t.dataset.id = d.id;
    t.innerHTML = '<div class="name"></div><div class="state"></div>';
    t.querySelector('.name').textContent = d.label;
    if (d.kind === 'rollo'){
      t.querySelector('.state').textContent = (s.moving ? 'moving ' + s.moving + ' · ' : '') + (s.position ?? '?') + ' %';
      t.insertAdjacentHTML('beforeend', '<div class="win"><div class="fabric"></div></div><div class="row"><button data-c="up">▲</button>' + (s.favourite != null ? '<button data-c="favourite">●</button>' : '') + '<button data-c="down">▼</button></div>');
      t.querySelector('.fabric').style.height = (s.position || 0) + '%';
      t.querySelectorAll('button').forEach(b => b.onclick = e => { e.stopPropagation(); request(d.id, {command: b.dataset.c}); });
    } else {
      const left = s.off_at ? Math.max(0, Math.ceil((Date.parse(s.off_at) - Date.now()) / 60000)) : null;
      t.querySelector('.state').textContent = s.online === false ? 'not answering' : (s.on ? 'on' + (left != null ? ' · off in ' + left + ' min' : '') : 'off');
      t.onclick = () => { post({type:'haptic', style:'light'}); request(d.id, {on: !s.on}); };
    }
    grid.appendChild(t);
  }
  const cooking = modes.get('cooking'); const m = document.getElementById('mode');
  m.className = cooking && cooking.active ? 'show' : '';
}
document.getElementById('endMode').onclick = () => { const reqId = 'r' + (++reqs); post({type:'mode', reqId, id:'cooking', body:{active:false}}); };
window.flat3d = { receive(msg){
  if (!msg || typeof msg !== 'object') return false;
  if (msg.type === 'snapshot'){ devices.clear(); for (const d of msg.devices || []) devices.set(d.id, d); modes.clear(); for (const x of msg.modes || []) modes.set(x.id, x); }
  else if (msg.type === 'state'){ const d = devices.get(msg.id); if (!d) return false; d.state = Object.assign({}, d.state, msg.state); }
  else if (msg.type === 'mode'){ modes.set(msg.mode.id, msg.mode); }
  else if (msg.type === 'device'){ const d = devices.get(msg.device && msg.device.id); if (!d) return false; d.label = msg.device.label; }
  else if (msg.type === 'result'){ const id = pending[msg.reqId]; delete pending[msg.reqId]; busy.delete(id); document.getElementById('line').textContent = msg.ok ? '' : (msg.message || msg.error); }
  else if (msg.type === 'connection'){ document.getElementById('line').textContent = msg.status === 'offline' ? 'Not connected · last known state' : ''; }
  else if (msg.type === 'config'){
    document.documentElement.classList.toggle('light', msg.theme === 'light');
    if (msg.insets) document.documentElement.style.setProperty('--bars', (msg.insets.bottom || 0) + 'px');
    prefs ??= msg.prefs;
    showPrefs();
  }
  else return false;
  render(); return true; } };
setInterval(render, 15000);
post({type:'ready', devices:['fan:fan_1','fan:fan_2','light:desk_lamp','rollo:blind_1','rollo:blind_2'], modes:['cooking']});
</script></body></html>
"""


IDENTITY_DIR = Path(__file__).resolve().parent.parent / "build" / "fake-flatd"


def identity(folder: Path, fresh: bool) -> tuple[Path, Path, str]:
    """The fake's key and certificate (made with openssl on first use, or anew), and its pin: the SHA-256 of the
    certificate's SubjectPublicKeyInfo, as flatd's contract defines `spki_sha256`."""
    key, cert = folder / "key.pem", folder / "cert.pem"
    if fresh or not (key.exists() and cert.exists()):
        folder.mkdir(parents=True, exist_ok=True)
        key.unlink(missing_ok=True)
        cert.unlink(missing_ok=True)
        previous = os.umask(0o077)
        try:
            subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(key)],
                           check=True, capture_output=True)
        finally:
            os.umask(previous)
        subprocess.run(["openssl", "req", "-new", "-x509", "-key", str(key), "-subj", "/CN=flatd", "-days", "730",
                        "-out", str(cert)], check=True, capture_output=True)
    public = subprocess.run(["openssl", "x509", "-in", str(cert), "-pubkey", "-noout"], check=True,
                            capture_output=True).stdout
    spki = subprocess.run(["openssl", "pkey", "-pubin", "-outform", "der"], input=public, check=True,
                          capture_output=True).stdout
    return key, cert, hashlib.sha256(spki).hexdigest()


class TLSServer(ThreadingHTTPServer):
    """HTTPS only, as flatd on the home network. The handshake runs in each connection's own thread."""
    daemon_threads = True

    def __init__(self, address, handler, context: ssl.SSLContext, arrival):
        super().__init__(address, handler)
        self.arrival = arrival
        self.socket = context.wrap_socket(self.socket, server_side=True, do_handshake_on_connect=False)

    def finish_request(self, request, client_address):
        self.arrival("tls_accept")
        try:
            request.settimeout(5)
            request.do_handshake()
            request.settimeout(None)
        except OSError:
            self.arrival("tls_failed")
            return          # not TLS, or a client that refused this identity: nothing was served
        super().finish_request(request, client_address)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--port", type=int, default=8790)
    parser.add_argument("--host", help="where to listen (default 0.0.0.0; 127.0.0.1 with --viewer or --devices)")
    parser.add_argument("--key", help="the key the app must send (default: a made-up fixed one; a fresh random one "
                                      "with --viewer or --devices)")
    parser.add_argument("--name", default="flatd (fake)", help="the Bonjour instance name")
    parser.add_argument("--no-bonjour", action="store_true")
    parser.add_argument("--travel", type=float, default=20, help="seconds a blind takes from open to closed")
    parser.add_argument("--latency", type=float, default=0, help="seconds every command waits before it answers")
    parser.add_argument("--extra", action="store_true", help="add a plug (More) besides the fans, lamp and blinds")
    parser.add_argument("--trv-confirm", type=float, default=8,
                        help="seconds until the thermostat reports a target sent to it (default 8)")
    parser.add_argument("--trv-target", type=float, default=21.0, help="initial thermostat target in °C (default 21)")
    parser.add_argument("--no-tiles", action="store_true", help="omit Home tile fields and the Lamp scene")
    parser.add_argument("--no-rename", action="store_true",
                        help="answer as a flatd before v1.3: renaming refused with 405, no default_label")
    parser.add_argument("--viewer", help="serve this HTML file at /viewer instead of the stand-in page "
                                         "(a local file; never commit a private page)")
    parser.add_argument("--devices", help='a local JSON list of devices instead of the made-up ones: '
                                          '[{"id": "fan:…", "label": "…"}, {"id": "rollo:…", "favourite": 48}, …]')
    parser.add_argument("--pairing", action="store_true", help="print the pairing code only, and exit")
    parser.add_argument("--new-identity", action="store_true",
                        help="make a new key and certificate, as if flatd had lost its identity")
    parser.add_argument("--identity-dir", type=Path, default=IDENTITY_DIR)
    parser.add_argument("--arrivals", type=Path, help="write TLS and request arrivals as JSON lines")
    parser.add_argument("--offline-contact", action="store_true", help="start with one door contact offline")
    parser.add_argument("--no-alarm", action="store_true", help="a flatd without an alarm (before v1.11, or none set up)")
    parser.add_argument("--entry-grace", type=float, default=90, help="seconds of the alarm's entry grace (default 90)")
    parser.add_argument("--alarm-report-down", action="store_true", help="the alarm's report.ok false (no remote alerts)")
    parser.add_argument("--remote-listener", action="store_true",
                        help="answer as flatd's remote listener: turning the alarm off is refused with 403")
    parser.add_argument("--turn-off-remote-port", type=int,
                        help="also serve the same fake alarm over a second loopback TLS identity for B447")
    parser.add_argument("--remote-url")
    parser.add_argument("--remote-pin")
    args = parser.parse_args()
    if (args.remote_url is None) != (args.remote_pin is None):
        parser.error("--remote-url and --remote-pin must be set together")
    if not 4 <= args.trv_target <= 30 or abs(round(args.trv_target * 10) - args.trv_target * 10) > 1e-6:
        parser.error("--trv-target must be 4 to 30 in steps of 0.1")
    if args.port in (8787, 8788) or args.turn_off_remote_port in (8787, 8788):
        sys.exit("8787 and 8788 are the real flatd's ports; pick another one.")

    private = bool(args.viewer or args.devices)
    # Local private files stay on this Mac: only loopback, no Bonjour, and a key nobody else knows (the simulator reaches
    # 127.0.0.1). Opening them to the network takes an explicit --host.
    if args.host is None:
        args.host = "127.0.0.1" if private else "0.0.0.0"
    if args.key is None:
        args.key = secrets.token_hex(16) if private else DEFAULT_KEY
    if private and args.host == "127.0.0.1":
        args.no_bonjour = True
    key_file, cert_file, pin = identity(args.identity_dir, args.new_identity)

    def pairing(port):
        return json.dumps({"url": f"https://127.0.0.1:{port}", "token": args.key, "spki_sha256": pin},
                          separators=(",", ":"))

    if args.pairing:
        if private and args.key != DEFAULT_KEY and "--key" not in sys.argv:
            sys.exit("With --viewer or --devices the key is made up anew on every start: pass --key to both runs, "
                     "or copy the pairing code the running fake printed.")
        print(pairing(args.port))
        return
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert_file, key_file)
    devices = json.loads(open(args.devices).read()) if args.devices else None
    viewer_file = Path(args.viewer) if args.viewer else None
    flat = Flat(travel=args.travel, extra=args.extra, devices=devices, renames=not args.no_rename,
                trv_confirm=args.trv_confirm, tiles=not (args.no_tiles or args.no_rename), alarm=not args.no_alarm,
                entry_grace=args.entry_grace, report_ok=not args.alarm_report_down, offline_contact=args.offline_contact,
                trv_target=args.trv_target)
    arrival_lock = threading.Lock()
    if args.arrivals:
        args.arrivals.write_text("")

    def arrival(event, **details):
        if args.arrivals:
            with arrival_lock, args.arrivals.open("a") as log:
                log.write(json.dumps({"event": event, **details}) + "\n")

    turn_off = FakeTurnOff(flat, key_file)
    remote = {"url": args.remote_url, "spki_sha256": args.remote_pin}
    remote_server = None
    if args.turn_off_remote_port is not None:
        remote_key, remote_cert, remote_pin = identity(args.identity_dir / "remote", args.new_identity)
        remote_context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        remote_context.minimum_version = ssl.TLSVersion.TLSv1_2
        remote_context.load_cert_chain(remote_cert, remote_key)
        remote_handler = make_handler(flat, args.key, args.latency, viewer_file, remote, arrival, True, turn_off)
        remote_server = TLSServer(("127.0.0.1", args.turn_off_remote_port), remote_handler, remote_context, arrival)
        remote = {"url": f"https://127.0.0.1:{remote_server.server_port}", "spki_sha256": remote_pin}
        threading.Thread(target=remote_server.serve_forever, daemon=True).start()
    handler = make_handler(flat, args.key, args.latency, viewer_file, remote, arrival, args.remote_listener, turn_off)
    server = TLSServer((args.host, args.port), handler, context, arrival)
    port = server.server_port

    def ticking():
        while True:
            time.sleep(1)
            flat.tick()

    threading.Thread(target=ticking, daemon=True).start()
    bonjour = None
    if not args.no_bonjour:
        bonjour = subprocess.Popen(["dns-sd", "-R", args.name, "_flatd._tcp", "local", str(port), "version=fake"],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def stop(*_):
        # Out of serve_forever through the same path as Ctrl-C (shutdown() from this thread would wait for itself).
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    print(f"fake flatd on https://127.0.0.1:{port}  identity: {' '.join(pin[i:i + 4] for i in range(0, 16, 4))}"
          + ("" if args.no_bonjour else f"  Bonjour: {args.name!r}"), flush=True)
    print(f"pairing code: {pairing(port)}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        if remote_server:
            remote_server.shutdown()
            remote_server.server_close()
        if bonjour:
            bonjour.terminate()


if __name__ == "__main__":
    main()
