"""Collect the UI runner's events, preferring the XCResult attachment to console output."""
import json
from pathlib import Path
import sys


PREFIX = "PHONE-TEST "
ATTACHMENT = "PHONE-TEST-events"


def attachment_lines(directory):
    manifest = directory / "manifest.json"
    if not manifest.is_file():
        return []
    lines = []
    for test in json.loads(manifest.read_text()):
        for attachment in test["attachments"]:
            if attachment["suggestedHumanReadableName"].startswith(ATTACHMENT):
                lines.extend((directory / attachment["exportedFileName"]).read_text().split("\n"))
    return lines


def collect(directory, log, destination, flow, run):
    lines = attachment_lines(directory) or log.read_text(errors="replace").split("\n")
    completed = False
    seen = set()
    with destination.open("a") as output:
        for line in lines:
            if not line.startswith(PREFIX):
                continue
            try:
                event = json.loads(line[len(PREFIX):])
            except ValueError:
                continue
            if not isinstance(event, dict) or event.get("flow") != flow or event.get("run") != run or line in seen:
                continue
            seen.add(line)
            print(line)
            output.write(line[len(PREFIX):] + "\n")
            completed |= event.get("step") == "flow-ended" and event.get("outcome") == "completed"
    return completed


if __name__ == "__main__":
    attachments, log, destination, flow, run = sys.argv[1:]
    sys.exit(0 if collect(Path(attachments), Path(log), Path(destination), flow, int(run)) else 1)
