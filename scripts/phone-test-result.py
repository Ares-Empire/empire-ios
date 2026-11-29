"""Collect phone test events and check the run outcome."""
import json
from pathlib import Path
import sys
from tempfile import NamedTemporaryFile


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


def collect(directory, log, destination, flow, run, status, session):
    seen = set()
    events = []
    for source in (lines(log), attachment_lines(directory)):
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
    endings = {e["outcome"] for e in events if e["step"] == "flow-ended"}
    passed = status == 0 and endings == {"completed"} and all(e["outcome"] != "failed" for e in events)
    events.sort(key=lambda event: str(event.get("time", "")))
    collected = []
    for event in events:
        if not passed and event["step"] == "flow-ended" and event["outcome"] == "completed":
            if "failed" in endings:
                continue
            reason = f"Run exited with status {status}." if status else "The run recorded a failure or conflicting ending."
            event = dict(event, outcome="failed", text=reason)
        collected.append(json.dumps(event, ensure_ascii=False))

    # A signal may repeat collection after the normal path writes this run.
    # Replace only that run, and make the replacement visible in one operation.
    with NamedTemporaryFile(mode="w", dir=destination.parent, delete=False) as output:
        replacement = Path(output.name)
    try:
        with replacement.open("w") as output:
            for line in lines(destination):
                event = json.loads(line)
                if (event.get("flow"), event.get("run"), event.get("session")) != (flow, run, session):
                    output.write(line + "\n")
            for line in collected:
                output.write(line + "\n")
        replacement.replace(destination)
    finally:
        replacement.unlink(missing_ok=True)
    for line in collected:
        print(PREFIX + line)
    return passed


if __name__ == "__main__":
    attachments, log, destination, flow, run, status, session = sys.argv[1:]
    sys.exit(0 if collect(Path(attachments), Path(log), Path(destination), flow, int(run),
                          int(status), session) else 1)
