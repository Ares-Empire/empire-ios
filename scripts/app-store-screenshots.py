#!/usr/bin/env python3
"""Aresium's App Store screenshots: six screens in English and German, 1320 x 2868, made-up sample data only.

    python3 scripts/app-store-screenshots.py                 # build, then all twelve
    python3 scripts/app-store-screenshots.py --skip-build    # use the app already built in build/app-store

Builds Aresium (Debug, for the simulator) into `build/app-store/` (git-ignored), makes a simulator of its own
(`claude-app-store`, iPhone 17 Pro Max, iOS 27.0; the 6.9-inch size covers every iPhone in App Store Connect) and
deletes it at the end, so no other simulator is touched. Each shot launches the app from the home screen with its
DEBUG sample arguments (the tour's made-up bank file, no login, no network) and takes the screenshot with AXe. The
status bar shows 9:41 (09:41 in German), full battery and signal. The images are written without transparency, as
App Store Connect wants them, to `docs/app-store/aresium/<en|de>/NN-name.png`; a contact sheet of all twelve goes to
`build/app-store/contact-sheet.png`. The texts of the page are in `docs/APP-STORE.md` → App Store page (Aresium 1.0).

Needs: Xcode 27 with the iOS 27.0 simulator runtime, AXe (/opt/homebrew/bin/axe), Python 3 with Pillow. Run it with
the Bash sandbox off (xcodebuild and the simulator). It waits while another xcodebuild runs.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from datetime import date, timedelta
from pathlib import Path

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    sys.exit("Pillow is missing: python3 -m pip install Pillow")

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "app-store"            # git-ignored: derived data, build log, contact sheet
OUT = ROOT / "docs" / "app-store" / "aresium"
AXE = shutil.which("axe") or "/opt/homebrew/bin/axe"

SIMULATOR_NAME = "claude-app-store"
DEVICE_TYPE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
SIZE = (1320, 2868)                             # App Store Connect's 6.9-inch portrait size
BUNDLE_ID = "de.ares-empire.aresium"
STATUS_BAR = ["--time", "9:41", "--batteryState", "discharging", "--batteryLevel", "100", "--cellularMode", "active",
              "--cellularBars", "4", "--wifiBars", "3", "--dataNetwork", "wifi"]

# Per language: the app's language and formats (launch arguments), the simulator's region (the status bar's clock is
# read from it when the simulator starts: en_US shows 9:41, de_DE 09:41) and the category the payment page opens in.
LANGUAGES = {
    "en": {"launch": ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"], "region": "en_US", "travel": "Travel"},
    "de": {"launch": ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"], "region": "de_DE", "travel": "Reisen"},
}

# The phone sample with only the tour's nine months (`-sampleTourOnly`), Travel ticked as well, so the made-up holiday
# flat is sorted, and opened on the first of this month, so the start screen shows last month, which is over. The
# account is called "Bank" (`-sampleAccountName`), so no screenshot names a real bank (owner, 2026-12-06).
OPENED_ON = date.today().replace(day=1)
LAST_MONTH = (OPENED_ON - timedelta(days=1)).strftime("%Y-%m")     # the holiday flat is paid 4 days before the 1st
SAMPLE = ["-sampleData", "-samplePhone", "-sampleTourOnly", "-sampleTick", "travel", "-sampleAccountName", "Bank",
          "-openedOn", OPENED_ON.isoformat()]


@dataclass(frozen=True)
class Shot:
    name: str            # file name without .png
    appearance: str      # light or dark
    wait: float          # seconds from launch to screenshot
    args: tuple[str, ...]


def shots(language: str) -> list[Shot]:
    travel = LANGUAGES[language]["travel"]
    return [
        # The start screen everybody gets first: last month's result, Income and Expenses, every month before.
        Shot("01-numbers", "dark", 12, (*SAMPLE,)),
        # Overview: the months' graph, the average and fixed costs, spending by category.
        Shot("02-overview", "dark", 10, (*SAMPLE, "-sampleOverview")),
        # An import's result line on the Categories layout: new, already there, sorted, not sorted.
        Shot("03-import", "dark", 10, (*SAMPLE, "-layout", "categories", "-sampleImportResult")),
        # A payment's page: the made-up holiday flat, half of it paid back by a made-up friend.
        Shot("04-payment", "dark", 10, (*SAMPLE, "-sampleCategory", travel, "-sampleMonth", LAST_MONTH,
                                        "-samplePhoneTransaction", "Ferienwohnung")),
        # A made-up receipt read on the phone (Vision and the engine), the check window.
        Shot("05-receipt", "dark", 14, (*SAMPLE, "-sampleReceipt")),
        # The start screen in light mode.
        Shot("06-numbers-light", "light", 12, (*SAMPLE,)),
    ]


# --- Shell helpers ----------------------------------------------------------------------------------------------------

def run(command: list[str], *, check: bool = True, log: Path | None = None) -> str:
    result = subprocess.run(command, capture_output=True, text=True)
    output = result.stdout + result.stderr
    if log:
        log.write_text(output)
    if check and result.returncode != 0:
        tail = "\n".join(output.strip().splitlines()[-30:])
        raise SystemExit(f"Failed ({result.returncode}): {' '.join(command)}\n{tail}" + (f"\nFull log: {log}" if log else ""))
    return output


def say(message: str) -> None:
    print(message, flush=True)


def wait_for_other_builds() -> None:
    """One build at a time on this Mac: waits while another xcodebuild runs (matched by process name only)."""
    while subprocess.run(["pgrep", "-x", "xcodebuild"], capture_output=True).returncode == 0:
        say("  another xcodebuild is running; waiting")
        time.sleep(10)


# --- Simulator --------------------------------------------------------------------------------------------------------

def own_simulators() -> list[str]:
    """UDIDs of every simulator named SIMULATOR_NAME (never any other)."""
    listing = json.loads(run(["xcrun", "simctl", "list", "devices", "-j"]))
    return [device["udid"] for devices in listing["devices"].values() for device in devices
            if device["name"] == SIMULATOR_NAME]


def delete_simulator(udid: str) -> None:
    run(["xcrun", "simctl", "shutdown", udid], check=False)
    run(["xcrun", "simctl", "delete", udid], check=False)


def boot(udid: str) -> None:
    run(["xcrun", "simctl", "boot", udid], check=False)                # fails harmlessly when already booted
    run(["xcrun", "simctl", "bootstatus", udid, "-b"])


def set_region(udid: str, region: str, language: str) -> None:
    """The simulator's region and language, then a restart (the status bar reads them when it starts)."""
    spawn = ["xcrun", "simctl", "spawn", udid, "defaults", "write", "-g"]
    run(spawn + ["AppleLocale", region])
    run(spawn + ["AppleLanguages", "-array", language])
    run(["xcrun", "simctl", "shutdown", udid])
    boot(udid)
    run(["xcrun", "simctl", "status_bar", udid, "override"] + STATUS_BAR)


def build(udid: str) -> Path:
    wait_for_other_builds()
    say("Building Aresium (Debug, simulator)")
    WORK.mkdir(parents=True, exist_ok=True)
    run(["xcodebuild", "-project", str(ROOT / "Aresium" / "Aresium.xcodeproj"), "-scheme", "Aresium",
         "-configuration", "Debug", "-sdk", "iphonesimulator", "-destination", f"platform=iOS Simulator,id={udid}",
         "-derivedDataPath", str(WORK / "DerivedData"), "build"], log=WORK / "build.log")
    return built_app()


def built_app() -> Path:
    path = WORK / "DerivedData" / "Build" / "Products" / "Debug-iphonesimulator" / "Aresium.app"
    if not path.exists():
        raise SystemExit(f"{path} is missing: run without --skip-build")
    return path


def screenshot(udid: str, shot: Shot, language: str) -> Path:
    """Launches the app from the home screen for one shot and saves the screenshot without an alpha channel."""
    run(["xcrun", "simctl", "terminate", udid, BUNDLE_ID], check=False)
    time.sleep(1)
    run(["xcrun", "simctl", "launch", udid, BUNDLE_ID, *shot.args, "-appearance", shot.appearance,
         *LANGUAGES[language]["launch"]])
    time.sleep(shot.wait)
    raw = WORK / "raw" / language / f"{shot.name}.png"
    raw.parent.mkdir(parents=True, exist_ok=True)
    run([AXE, "screenshot", "--udid", udid, "--output", str(raw)])
    image = Image.open(raw)
    if image.size != SIZE:
        raise SystemExit(f"{raw}: expected {SIZE[0]} x {SIZE[1]}, got {image.size}")
    path = OUT / language / f"{shot.name}.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    image.convert("RGB").save(path, optimize=True)
    return path


# --- Contact sheet ----------------------------------------------------------------------------------------------------

def contact_sheet() -> Path:
    """All screenshots, one row per language, on a mid-grey background."""
    rows = [(language, sorted((OUT / language).glob("*.png"))) for language in LANGUAGES]
    thumb_w = 330
    thumb_h = round(SIZE[1] * thumb_w / SIZE[0])
    label_h, gap = 40, 16
    columns = max(len(files) for _, files in rows)
    sheet = Image.new("RGB", (gap + columns * (thumb_w + gap), gap + len(rows) * (label_h + thumb_h + gap)),
                      (150, 152, 156))
    font = ImageFont.load_default()
    for r, (language, files) in enumerate(rows):
        y = gap + r * (label_h + thumb_h + gap)
        label = Image.new("L", (200, 14), 0)
        ImageDraw.Draw(label).text((0, 1), language.upper(), fill=255, font=font)
        sheet.paste((20, 20, 22), (gap, y), label.resize((600, 42), Image.Resampling.NEAREST))
        for c, file in enumerate(files):
            image = Image.open(file).convert("RGB").resize((thumb_w, thumb_h), Image.Resampling.LANCZOS)
            sheet.paste(image, (gap + c * (thumb_w + gap), y + label_h))
    path = WORK / "contact-sheet.png"
    sheet.save(path, optimize=True)
    return path


# --- Main -------------------------------------------------------------------------------------------------------------

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--skip-build", action="store_true", help="use the app already built in build/app-store")
    options = parser.parse_args()

    started = time.time()
    WORK.mkdir(parents=True, exist_ok=True)
    for udid in own_simulators():                                       # left over from an interrupted run
        delete_simulator(udid)
    say(f"Making the simulator {SIMULATOR_NAME}")
    udid = run(["xcrun", "simctl", "create", SIMULATOR_NAME, DEVICE_TYPE, RUNTIME]).strip()
    try:
        boot(udid)
        app = built_app() if options.skip_build else build(udid)
        run(["xcrun", "simctl", "install", udid, str(app)])
        for language, settings in LANGUAGES.items():
            say(f"{language}: {settings['region']}")
            set_region(udid, settings["region"], language)
            for old in (OUT / language).glob("*.png"):                  # a renamed or dropped shot leaves no file
                old.unlink()
            for shot in shots(language):
                path = screenshot(udid, shot, language)
                say(f"  {path.relative_to(ROOT)}  {path.stat().st_size / 1024:.0f} KB")
        run(["xcrun", "simctl", "terminate", udid, BUNDLE_ID], check=False)
    finally:
        delete_simulator(udid)
        say(f"Deleted the simulator {SIMULATOR_NAME}")
    say(f"Contact sheet: {contact_sheet().relative_to(ROOT)}")
    say(f"Took {(time.time() - started) / 60:.1f} min")


if __name__ == "__main__":
    main()
