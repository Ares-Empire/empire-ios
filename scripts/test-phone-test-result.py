"""Regression tests for the phone test collector and recovery instructions."""
from contextlib import redirect_stderr, redirect_stdout
from importlib.machinery import SourceFileLoader
from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest


collector = SourceFileLoader("phone_test_result", str(Path(__file__).with_name("phone-test-result.py"))).load_module()


class CollectorTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.manifest = self.root / "manifest.json"
        self.console = self.root / "console.log"
        self.journal = self.root / "baseline.jsonl"
        self.output = self.root / "events.jsonl"
        self.stdout = StringIO()
        self.stderr = StringIO()

    def event(self, step, outcome, flow="wifi", **fields):
        fields.setdefault("session", "current")
        return "PHONE-TEST " + json.dumps(dict(step=step, outcome=outcome, flow=flow, run=1, **fields)) + "\n"

    def collect(self, flow="wifi"):
        with redirect_stdout(self.stdout), redirect_stderr(self.stderr):
            return collector.collect(self.root, self.console, self.output, flow, 1, self.journal, "current")

    def test_merges_partial_attachment_and_console_without_duplicates(self):
        completed = self.event("flow-ended", "completed")
        baseline = self.event("wifi-starting-state", "on")
        restored = self.event("wifi-restoration", "on")
        self.console.write_text(baseline + completed)
        (self.root / "events.txt").write_text(baseline + restored)
        self.manifest.write_text(json.dumps([None, {"attachments": [
            {}, {"suggestedHumanReadableName": "PHONE-TEST-events", "exportedFileName": "events.txt"}
        ]}]))
        self.assertTrue(self.collect())
        self.assertEqual(len(self.output.read_text().splitlines()), 3)
        self.assertEqual(self.stderr.getvalue(), "")

    def test_malformed_manifest_keeps_console_and_reports_unverified_wifi(self):
        self.manifest.write_text("not JSON")
        self.console.write_text(self.event("wifi-starting-state", "on") + self.event("wifi-restoration", "unknown"))
        (self.root / "events.txt").write_text(self.event("tap-wifi", "started"))
        self.assertFalse(self.collect())
        self.assertEqual(len(self.output.read_text().splitlines()), 3)
        self.assertEqual(self.stderr.getvalue(), "Wi-Fi was on: switch it on.\n")

    def test_crash_recovers_only_current_conditioner_baseline(self):
        self.journal.write_text(
            self.event("nlc-starting-switch", "on", "nlc", session="previous")
            + self.event("nlc-starting-switch", "off", "nlc", session="current")
            + self.event("nlc-starting-profile", "observed", "nlc", session="current", text="Fake profile")
        )
        self.assertFalse(self.collect("nlc"))
        self.assertEqual(self.stderr.getvalue(), 'Network Link Conditioner was off: switch it off.\n'
                         'Network Link Conditioner profile was "Fake profile": select it.\n')

    def test_failure_takes_precedence_over_completion(self):
        self.console.write_text(self.event("flow-ended", "failed") + self.event("flow-ended", "completed"))
        self.assertFalse(self.collect())


if __name__ == "__main__":
    unittest.main()
