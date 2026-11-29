"""Collect phone test events and report any setting that still needs restoration."""
import json
from pathlib import Path
import sys


PREFIX = "PHONE-TEST "
ATTACHMENT = "PHONE-TEST-events"


def lines(path):
    try:
        return path.read_text(errors="replace").splitlines()
    except OSError:
        return []


def attachment_lines(directory):
    try:
        manifest = json.loads((directory / "manifest.json").read_text())
    except (OSError, ValueError):
        manifest = []
    filenames = set()
    for test in manifest if isinstance(manifest, list) else []:
        attachments = test.get("attachments") if isinstance(test, dict) else None
        if not isinstance(attachments, list):
            continue
        for attachment in attachments:
            if not isinstance(attachment, dict):
                continue
            name = attachment.get("suggestedHumanReadableName")
            filename = attachment.get("exportedFileName")
            if (isinstance(name, str) and name.startswith(ATTACHMENT)
                    and isinstance(filename, str) and Path(filename).name == filename):
                filenames.add(filename)
    # The export is already filtered to PHONE-TEST attachments. With a damaged
    # manifest, recover text events directly from the exported files.
    filenames.update(path.name for path in directory.glob("*.txt"))
    for filename in sorted(filenames):
        if filename not in {"", ".", "..", "manifest.json"}:
            path = directory / filename
            if path.is_file() and not path.is_symlink():
                yield from lines(path)


def restoration_instructions(events, flow):
    if any(e["step"] == "setting-action" and e["outcome"] == "no-mutation" for e in events):
        return []
    verified = not any(e["outcome"] == "restoration-failed" for e in events)
    # A final reread is the only event that clears the obligation to restore.
    if flow == "wifi":
        start = next((e["outcome"] for e in events if e["step"] == "wifi-starting-state"), None)
        if verified and start in {"on", "disconnected"} and any(
            e["step"] == "wifi-restoration" and e["outcome"] == start for e in events
        ):
            return []
        if start == "on":
            return ["Wi-Fi was on: switch it on."]
        if start == "disconnected":
            return ["Wi-Fi was temporarily disconnected: disconnect it in Control Center."]
    if flow == "nlc":
        start = next((e["outcome"] for e in events if e["step"] == "nlc-starting-switch"), None)
        profile = next((e.get("text") for e in events if e["step"] == "nlc-starting-profile"), None)
        if verified and start in {"on", "off"} and isinstance(profile, str) and profile and any(
            e["step"] == "nlc-restoration" and e["outcome"] == start and e.get("text") == profile for e in events
        ):
            return []
        result = []
        if start == "off":
            result.append("Network Link Conditioner was off: switch it off.")
        if isinstance(profile, str) and profile:
            result.append(f"Network Link Conditioner profile was {json.dumps(profile, ensure_ascii=False)}: select it.")
        if start == "on":
            result.append("Network Link Conditioner was on: switch it on.")
        return result
    return []


def collect(directory, log, destination, flow, run, journal=None, session=None):
    seen = set()
    events = []
    sources = [lines(log), attachment_lines(directory)]
    if journal is not None:
        sources.append(lines(journal))
    for source in sources:
        for line in source:
            if not line.startswith(PREFIX):
                continue
            try:
                event = json.loads(line[len(PREFIX):])
            except ValueError:
                continue
            if (not isinstance(event, dict) or event.get("flow") != flow or event.get("run") != run
                    or not isinstance(event.get("step"), str) or not isinstance(event.get("outcome"), str)
                    or event.get("session") != session):
                continue
            canonical = json.dumps(event, sort_keys=True, ensure_ascii=False)
            if canonical not in seen:
                seen.add(canonical)
                events.append(event)
    events.sort(key=lambda event: str(event.get("time", "")))
    with destination.open("a") as output:
        for event in events:
            line = json.dumps(event, ensure_ascii=False)
            print(PREFIX + line)
            output.write(line + "\n")

    instructions = restoration_instructions(events, flow)
    for instruction in instructions:
        print(instruction, file=sys.stderr)
    endings = {e["outcome"] for e in events if e["step"] == "flow-ended"}
    return endings == {"completed"} and not instructions


if __name__ == "__main__":
    attachments, log, destination, flow, run, journal, session = sys.argv[1:]
    sys.exit(0 if collect(Path(attachments), Path(log), Path(destination), flow, int(run),
                          Path(journal), session) else 1)
