#!/usr/bin/env python3
"""Aresium's App Store screenshots: seven captioned screens in English and German, 1320 x 2868, made-up sample data only.

    python3 scripts/app-store-screenshots.py                  # build, take the screens, caption all fourteen
    python3 scripts/app-store-screenshots.py --skip-build     # use the app already built in build/app-store
    python3 scripts/app-store-screenshots.py --captions-only  # caption the screens already taken (no simulator)
    python3 scripts/app-store-screenshots.py --only 07        # build, take and caption shot 07 alone (both languages)

Builds Aresium (Debug, for the simulator) into `build/app-store/` (git-ignored), makes a simulator of its own
(`claude-app-store`, iPhone 17 Pro Max, iOS 27.0; the 6.9-inch size covers every iPhone in App Store Connect) and
deletes it at the end, so no other simulator is touched. Each shot launches the app from the home screen with its
DEBUG sample arguments (the tour's made-up bank file, no login, no network) and takes the screenshot with AXe. The
status bar shows 9:41 (09:41 in German), full battery and signal. The plain screens are kept in
`build/app-store/raw/<en|de>/`.

Then each screen gets its caption: the website's look (aresium.de, `aresium/src/web/login-page.ts`: near-black, a faint
grid, a soft dark-red glow, the screen in its phone frame), the caption in Space Grotesk above the phone. Headless
Chrome renders the page (its own throwaway profile; Pillow here has no FreeType for the font). One font size serves
all fourteen: the largest at which every caption's longest line fits. The images are written without transparency, as
App Store Connect wants them, to `docs/app-store/aresium/<en|de>/NN-name.png`; a contact sheet of all fourteen goes to
`build/app-store/contact-sheet.png`. The page's texts are in `docs/APP-STORE.md` → App Store page (Aresium).

Needs: Xcode 27 with the iOS 27.0 simulator runtime, AXe (/opt/homebrew/bin/axe), Google Chrome (or `CHROME=<path>`),
Python 3 with Pillow. Run it with the Bash sandbox off (xcodebuild and the simulator). It waits while another
xcodebuild runs.
"""

from __future__ import annotations

import argparse
import base64
import html
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from datetime import date, timedelta
from pathlib import Path
from string import Template

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    sys.exit("Pillow is missing: python3 -m pip install Pillow")

ROOT = Path(__file__).resolve().parent.parent
WORK = ROOT / "build" / "app-store"            # git-ignored: derived data, build log, plain screens, contact sheet
RAW = WORK / "raw"
OUT = ROOT / "docs" / "app-store" / "aresium"
AXE = shutil.which("axe") or "/opt/homebrew/bin/axe"
FONT = ROOT / "Shared" / "Fonts" / "SpaceGrotesk-Variable.ttf"

SIMULATOR_NAME = "claude-app-store"
DEVICE_TYPE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
SIZE = (1320, 2868)                             # App Store Connect's 6.9-inch portrait size
BUNDLE_ID = "de.ares-empire.aresium"
STATUS_BAR = ["--time", "9:41", "--batteryState", "discharging", "--batteryLevel", "100", "--cellularMode", "active",
              "--cellularBars", "4", "--wifiBars", "3", "--dataNetwork", "wifi"]

# Per language: the app's language and formats (launch arguments), the simulator's region (the status bar's clock is
# read from it when the simulator starts: en_US shows 9:41, de_DE 09:41), the categories the pages open in and the
# made-up savings account's name (screen 7).
LANGUAGES = {
    "en": {"launch": ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB"], "region": "en_US",
           "travel": "Travel", "eating_out": "Eating out", "savings_account": "Savings"},
    "de": {"launch": ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"], "region": "de_DE",
           "travel": "Reisen", "eating_out": "Essen gehen", "savings_account": "Sparkonto"},
}

# The phone sample with only the tour's nine months (`-sampleTourOnly`), Travel ticked as well (screen 6's made-up
# holiday house is in Travel), and opened on the first of this month, so the start screen shows last month, which is
# over. The account is called "Bank" (`-sampleAccountName`), so no screenshot names a real bank (owner, 2026-12-06).
OPENED_ON = date.today().replace(day=1)
LAST_MONTH = (OPENED_ON - timedelta(days=1)).strftime("%Y-%m")     # the holiday house is paid on its 20th
SAMPLE = ["-sampleData", "-samplePhone", "-sampleTourOnly", "-sampleTick", "travel", "-sampleAccountName", "Bank",
          "-openedOn", OPENED_ON.isoformat()]


@dataclass(frozen=True)
class Shot:
    name: str            # file name without .png
    appearance: str      # light or dark
    wait: float          # seconds from launch to screenshot
    args: tuple[str, ...]
    caption: str         # the text above the phone; "\n" ends its first line (two lines at most)


def shots(language: str) -> list[Shot]:
    """The seven, in the store's order: one story from the month's result to money paid back, then the accounts."""
    settings = LANGUAGES[language]
    english = language == "en"

    def caption(en: str, de: str) -> str:
        return en if english else de

    return [
        # The start screen everybody gets first: last month's result, Income and Expenses, every month before.
        Shot("01-month", "dark", 12, (*SAMPLE,),
             caption("See where\nyour money goes", "Sieh, wohin\ndein Geld geht")),
        # An import's result line (new, already there, sorted, not sorted) over the Categories layout.
        Shot("02-import", "dark", 10, (*SAMPLE, "-layout", "categories", "-sampleImportResult"),
             caption("Your bank’s file,\nsorted automatically", "Die Datei deiner Bank,\nautomatisch sortiert")),
        # Settings in the light look: "Your data on this iPhone", the line that the payments are kept only there, the
        # Face ID lock. No sign-in anywhere.
        Shot("03-private", "light", 12, (*SAMPLE, "-openSheet", "settings"),
             caption("Private. We never see\nyour payments.", "Privat. Wir sehen\ndeine Buchungen nie.")),
        # A made-up restaurant's page: its months in a graph and as rows (Numbers layout, which shows the graph).
        Shot("04-shop", "dark", 12, (*SAMPLE, "-layout", "numbers", "-sampleCategory", settings["eating_out"],
                                     "-sampleMonth", LAST_MONTH, "-openName", "Restaurant Fiktiva"),
             caption("What a shop costs you,\nmonth by month", "Was dich ein Geschäft\nkostet, Monat für Monat")),
        # The fixed costs page, Expenses: the contracts with their amount and next date, the total a month and a year.
        # `-sampleMadeUpNames` puts made-up names in place of the four real companies in the tour's file.
        Shot("05-fixed-costs", "dark", 12, (*SAMPLE, "-sampleMadeUpNames", "-openFixedCosts", "expenses"),
             caption("Your fixed costs,\na month and a year", "Deine Fixkosten,\nim Monat und im Jahr")),
        # A payment's page: a made-up holiday house for four (`-sampleSharedBill`), three friends' quarters paid back
        # and linked, "Your share, €120.00, counts as spent."
        Shot("06-paid-back", "dark", 12, (*SAMPLE, "-sampleSharedBill", "-sampleCategory", settings["travel"],
                                          "-sampleMonth", LAST_MONTH, "-samplePhoneTransaction", "Ferienhaus"),
             caption("Shared a bill?\nOnly your share counts.", "Geteilte Rechnung?\nNur dein Anteil zählt.")),
        # The Accounts page (1.2) at last month, as Numbers' Accounts row opens it: the balance graph with a point per
        # month (last month's marked), today's total, the month's card and two accounts at the month's end with their
        # change: "Bank" and a made-up savings account (`-sampleSavingsAccount`, €200 a month moved to it from Bank).
        Shot("07-accounts", "dark", 12, (*SAMPLE, "-sampleSavingsAccount", settings["savings_account"],
                                         "-layout", "numbers", "-openAccounts", LAST_MONTH),
             caption("Every account,\nmonth by month", "Jedes Konto,\nMonat für Monat")),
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


def chosen(language: str, only: str | None) -> list[Shot]:
    """The language's shots, or only those whose name starts with `only` ("07")."""
    return [shot for shot in shots(language) if only is None or shot.name.startswith(f"{only}-")]


def screenshot(udid: str, shot: Shot, language: str) -> Path:
    """Launches the app from the home screen for one shot and keeps the plain screen, without an alpha channel."""
    run(["xcrun", "simctl", "terminate", udid, BUNDLE_ID], check=False)
    time.sleep(1)
    run(["xcrun", "simctl", "launch", udid, BUNDLE_ID, *shot.args, "-appearance", shot.appearance,
         *LANGUAGES[language]["launch"]])
    time.sleep(shot.wait)
    path = RAW / language / f"{shot.name}.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    run([AXE, "screenshot", "--udid", udid, "--output", str(path)])
    image = Image.open(path)
    if image.size != SIZE:
        raise SystemExit(f"{path}: expected {SIZE[0]} x {SIZE[1]}, got {image.size}")
    image.convert("RGB").save(path, optimize=True)
    return path


def take_screens(skip_build: bool, only: str | None) -> None:
    """Every plain screen of both languages (or the `only` one) into build/app-store/raw, on a simulator made and
    deleted here."""
    for udid in own_simulators():                                       # left over from an interrupted run
        delete_simulator(udid)
    say(f"Making the simulator {SIMULATOR_NAME}")
    udid = run(["xcrun", "simctl", "create", SIMULATOR_NAME, DEVICE_TYPE, RUNTIME]).strip()
    try:
        boot(udid)
        app = built_app() if skip_build else build(udid)
        run(["xcrun", "simctl", "install", udid, str(app)])
        for language, settings in LANGUAGES.items():
            say(f"{language}: {settings['region']}")
            set_region(udid, settings["region"], language)
            if only is None:
                for old in (RAW / language).glob("*.png"):              # a renamed or dropped shot leaves no file
                    old.unlink()
            for shot in chosen(language, only):
                path = screenshot(udid, shot, language)
                say(f"  {path.relative_to(ROOT)}")
        run(["xcrun", "simctl", "terminate", udid, BUNDLE_ID], check=False)
    finally:
        delete_simulator(udid)
        say(f"Deleted the simulator {SIMULATOR_NAME}")


# --- Captions ---------------------------------------------------------------------------------------------------------

# The layout, in pixels of the 1320 x 2868 image. The phone frame is the website's (aresium.de's `.phone`): the screen's
# corners 14% of its width, a 10 px bezel and a 2 px rim at a 268 px screen, scaled to this screen's width.
SCREEN_W = 1000                                 # the screenshot's width inside the phone (76% of its own)
SCREEN_H = round(SCREEN_W * SIZE[1] / SIZE[0])
BEZEL = round(SCREEN_W * 10 / 268)
RIM = round(SCREEN_W * 2 / 268)
PHONE_W = SCREEN_W + 2 * (BEZEL + RIM)
PHONE_H = SCREEN_H + 2 * (BEZEL + RIM)
PHONE_BOTTOM = 96                               # space under the phone
PHONE_TOP = SIZE[1] - PHONE_BOTTOM - PHONE_H    # the caption is centred in the band above it
CAPTION_WIDTH = SIZE[0] - 2 * 80                # the longest line's room
CAPTION_MAX = 116                               # px; smaller only when a line would not fit
GRID = 132                                      # the background grid's square (the website's 48 px, at store size)

# Colours and gradients as on the website (`:root` and `.phone` in aresium's login-page.ts): --bg, --text, --glow.
PAGE = Template("""<!doctype html>
<html lang="$lang"><head><meta charset="utf-8"><style>
  @font-face { font-family: "Space Grotesk"; src: url(data:font/ttf;base64,$font) format("truetype");
    font-weight: 300 700; font-display: block; }
  * { box-sizing: border-box; }
  html, body { margin: 0; width: ${width}px; height: ${height}px; overflow: hidden; }
  body {
    position: relative; color: #f6f7fb; font-family: "Space Grotesk", sans-serif;
    background: radial-gradient(85% 1500px at 50% 0%, rgba(196, 36, 58, 0.15), transparent 70%) no-repeat, #08090c;
  }
  .grid {
    position: absolute; inset: 0;
    background:
      linear-gradient(90deg, rgba(255,255,255,0.055) 2px, transparent 2px) ${grid_x}px 0 / ${grid}px ${grid}px,
      linear-gradient(rgba(255,255,255,0.055) 2px, transparent 2px) 0 0 / ${grid}px ${grid}px;
    mask-image: radial-gradient(140% 110% at 50% 0%, #000 40%, rgba(0,0,0,0.3) 100%);
  }
  .caption {
    position: absolute; left: 0; right: 0; top: 0; height: ${phone_top}px;
    display: flex; flex-direction: column; justify-content: center; align-items: center; text-align: center;
    font-size: ${size}px; line-height: 1.12; font-weight: 600; letter-spacing: -0.01em;
  }
  .caption span { display: block; white-space: nowrap; }
  .halo {
    position: absolute; left: ${halo_left}px; top: ${halo_top}px; width: ${halo_w}px; height: ${halo_h}px;
    background: radial-gradient(closest-side, rgba(196, 36, 58, 0.18), rgba(196, 36, 58, 0.05) 55%, transparent);
  }
  .phone {
    position: absolute; left: ${phone_left}px; top: ${phone_top}px; width: ${phone_w}px; padding: ${bezel}px;
    border: ${rim}px solid transparent; border-radius: ${phone_r}px;
    background:
      linear-gradient(#050507, #050507) padding-box,
      linear-gradient(155deg, #b3b7c1, #565a64 16%, #2b2d33 42%, #3d4048 68%, #a2a6b0) border-box;
    box-shadow: 0 0 0 3px rgba(0,0,0,0.85), 0 100px 180px -70px rgba(0,0,0,0.9);
  }
  .phone img { display: block; width: ${screen_w}px; height: ${screen_h}px; border-radius: ${screen_r}px; background: #000; }
</style></head><body>
  <div class="grid"></div>
  <div class="caption">$lines</div>
  <div class="halo"></div>
  <div class="phone"><img alt="" src="data:image/png;base64,$screen"></div>
</body></html>
""")

# Measures every caption line at 100 px; prints the widths into the page, which Chrome's --dump-dom returns.
MEASURE = Template("""<!doctype html>
<html><head><meta charset="utf-8"><style>
  @font-face { font-family: "Space Grotesk"; src: url(data:font/ttf;base64,$font) format("truetype");
    font-weight: 300 700; font-display: block; }
  body { margin: 0; font-family: "Space Grotesk", sans-serif; font-size: 100px; font-weight: 600;
    letter-spacing: -0.01em; }
  span { white-space: nowrap; }
</style></head><body>
  $lines
  <pre id="out"></pre>
  <script>
    document.fonts.load('600 100px "Space Grotesk"').then(() => document.fonts.ready).then(() => {
      const widths = [...document.querySelectorAll("span")].map((span) => span.getBoundingClientRect().width);
      const loaded = [...document.fonts].every((face) => face.status === "loaded");
      document.getElementById("out").textContent = JSON.stringify({ loaded, widths });
    });
  </script>
</body></html>
""")


def chrome_binary() -> str:
    candidates = [os.environ.get("CHROME", ""), "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                  shutil.which("google-chrome") or "", shutil.which("chromium") or ""]
    for candidate in candidates:
        if candidate and Path(candidate).exists():
            return candidate
    raise SystemExit("Google Chrome is missing (or set CHROME=<path to its binary>)")


class Chrome:
    """Headless Chrome with a throwaway profile of its own, so a Chrome that is open stays untouched."""

    def __init__(self) -> None:
        self.binary = chrome_binary()
        self.profile = tempfile.TemporaryDirectory(prefix="app-store-chrome-")

    def __enter__(self) -> "Chrome":
        return self

    def __exit__(self, *_: object) -> None:
        self.profile.cleanup()

    def run(self, page: Path, *mode: str) -> str:
        command = [self.binary, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                   "--no-first-run", "--no-default-browser-check", f"--user-data-dir={self.profile.name}",
                   f"--window-size={SIZE[0]},{SIZE[1]}", "--virtual-time-budget=10000", *mode, page.as_uri()]
        result = subprocess.run(command, capture_output=True, text=True, timeout=120)
        if result.returncode != 0:
            raise SystemExit(f"Chrome failed ({result.returncode}) on {page}:\n{result.stderr[-2000:]}")
        return result.stdout


def caption_lines(caption: str) -> list[str]:
    lines = caption.split("\n")
    if not 1 <= len(lines) <= 2 or not all(line.strip() for line in lines):
        raise SystemExit(f"A caption has one or two lines: {caption!r}")
    return lines


def caption_size(chrome: Chrome, font: str, folder: Path) -> int:
    """The one font size for every caption: the largest (up to CAPTION_MAX) at which the widest line fits."""
    lines = [line for language in LANGUAGES for shot in shots(language) for line in caption_lines(shot.caption)]
    page = folder / "measure.html"
    page.write_text(MEASURE.substitute(font=font, lines="<br>".join(f"<span>{html.escape(line)}</span>" for line in lines)))
    dom = chrome.run(page, "--dump-dom")
    found = re.search(r'<pre id="out">(.*?)</pre>', dom, re.S)
    if not found or not found.group(1):
        raise SystemExit("Chrome did not measure the captions")
    measured = json.loads(html.unescape(found.group(1)))
    if not measured["loaded"] or len(measured["widths"]) != len(lines):
        raise SystemExit(f"Space Grotesk did not load for the measurement: {measured}")
    widest = max(measured["widths"])
    return min(CAPTION_MAX, int(100 * CAPTION_WIDTH / widest))


def compose(chrome: Chrome, font: str, folder: Path, screen: Path, shot: Shot, language: str, size: int) -> Path:
    """One captioned image: the page rendered by Chrome, written without an alpha channel."""
    scaled = Image.open(screen).convert("RGB").resize((SCREEN_W, SCREEN_H), Image.Resampling.LANCZOS)
    buffer = io.BytesIO()
    scaled.save(buffer, format="PNG")
    halo_w, halo_h = SCREEN_W * 2, round(SCREEN_W * 2.7)
    page = folder / f"{language}-{shot.name}.html"
    page.write_text(PAGE.substitute(
        lang=language, font=font, width=SIZE[0], height=SIZE[1], size=size, grid=GRID,
        grid_x=(SIZE[0] // 2 - GRID // 2) % GRID,
        lines="".join(f"<span>{html.escape(line)}</span>" for line in caption_lines(shot.caption)),
        halo_left=(SIZE[0] - halo_w) // 2, halo_top=PHONE_TOP + PHONE_H // 2 - halo_h // 2, halo_w=halo_w, halo_h=halo_h,
        phone_left=(SIZE[0] - PHONE_W) // 2, phone_top=PHONE_TOP, phone_w=PHONE_W, bezel=BEZEL, rim=RIM,
        phone_r=round(SCREEN_W * 0.14) + BEZEL + RIM, screen_w=SCREEN_W, screen_h=SCREEN_H,
        screen_r=round(SCREEN_W * 0.14), screen=base64.b64encode(buffer.getvalue()).decode("ascii")))
    rendered = folder / f"{language}-{shot.name}.png"
    chrome.run(page, f"--screenshot={rendered}")
    image = Image.open(rendered)
    if image.size != SIZE:
        raise SystemExit(f"{rendered}: expected {SIZE[0]} x {SIZE[1]}, got {image.size}")
    path = OUT / language / f"{shot.name}.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    image.convert("RGB").save(path, optimize=True)
    return path


def caption_all(only: str | None) -> None:
    """Every plain screen in build/app-store/raw (or the `only` one), captioned into docs/app-store/aresium/<en|de>/;
    the font size is still measured over all the captions."""
    missing = [RAW / language / f"{shot.name}.png" for language in LANGUAGES for shot in shots(language)
               if not (RAW / language / f"{shot.name}.png").exists()]
    if missing:
        raise SystemExit(f"Missing plain screens (run without --captions-only): {', '.join(map(str, missing))}")
    font = base64.b64encode(FONT.read_bytes()).decode("ascii")
    with Chrome() as chrome, tempfile.TemporaryDirectory(prefix="app-store-pages-") as pages:
        folder = Path(pages)
        size = caption_size(chrome, font, folder)
        say(f"Captions at {size} px")
        for language in LANGUAGES:
            if only is None:
                for old in (OUT / language).glob("*.png"):              # a renamed or dropped shot leaves no file
                    old.unlink()
            for shot in chosen(language, only):
                path = compose(chrome, font, folder, RAW / language / f"{shot.name}.png", shot, language, size)
                say(f"  {path.relative_to(ROOT)}  {path.stat().st_size / 1024:.0f} KB")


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
    parser.add_argument("--captions-only", action="store_true",
                        help="caption the plain screens already in build/app-store/raw (no build, no simulator)")
    parser.add_argument("--only", metavar="NN", help="take and caption only the shot whose number is NN (e.g. 07)")
    options = parser.parse_args()
    if options.only is not None and not any(chosen(language, options.only) for language in LANGUAGES):
        parser.error(f"no shot {options.only}: the shots are {', '.join(shot.name for shot in shots('en'))}")

    started = time.time()
    WORK.mkdir(parents=True, exist_ok=True)
    if not options.captions_only:
        take_screens(options.skip_build, options.only)
    caption_all(options.only)
    say(f"Contact sheet: {contact_sheet().relative_to(ROOT)}")
    say(f"Took {(time.time() - started) / 60:.1f} min")


if __name__ == "__main__":
    main()
