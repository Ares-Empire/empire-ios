"""Regression tests for merging phone test events and recording the run outcome."""
from contextlib import redirect_stdout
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
        self.output = self.root / "events.jsonl"

    def event(self, step, outcome, session="current"):
        return dict(step=step, outcome=outcome, flow="shortcut", run=1, session=session)

    def write_events(self, path, *events):
        path.write_text("".join("PHONE-TEST " + json.dumps(event) + "\n" for event in events))

    def collect(self, status=0):
        with redirect_stdout(StringIO()):
            return collector.collect(self.root, self.console, self.output, "shortcut", 1, status, "current")

    def written_events(self):
        return [json.loads(line) for line in self.output.read_text().splitlines()]

    def test_merges_partial_attachment_and_console_without_duplicates(self):
        tap = self.event("tap-shortcut", "tap-dispatching")
        observation = self.event("shortcut-result", "observed")
        completed = self.event("flow-ended", "completed")
        self.write_events(self.console, tap, completed)
        self.write_events(self.root / "events.txt", tap, observation, self.event("flow-ended", "failed", "previous"))
        self.manifest.write_text(json.dumps([None, {"attachments": [
            {}, {"suggestedHumanReadableName": "PHONE-TEST-events", "exportedFileName": "events.txt"}
        ]}]))
        self.assertTrue(self.collect())
        self.assertCountEqual(self.written_events(), [tap, observation, completed])

    def test_malformed_manifest_keeps_partial_console_and_attachment(self):
        self.manifest.write_text("not JSON")
        tap = self.event("tap-shortcut", "tap-dispatching")
        observation = self.event("shortcut-result", "observed")
        self.write_events(self.console, tap)
        self.write_events(self.root / "events.txt", observation)
        self.assertFalse(self.collect())
        self.assertCountEqual(self.written_events(), [tap, observation])

    def test_failure_takes_precedence_over_completion(self):
        failure = self.event("flow-ended", "failed")
        self.write_events(self.console, failure)
        self.write_events(self.root / "events.txt", self.event("flow-ended", "completed"))
        self.assertFalse(self.collect())
        self.assertEqual(self.written_events(), [failure])

    def test_failure_in_any_step_prevents_completion(self):
        failure = self.event("tap-shortcut", "failed")
        self.write_events(self.console, failure, self.event("flow-ended", "completed"))
        self.assertFalse(self.collect())
        self.assertEqual(self.written_events(), [
            failure, dict(self.event("flow-ended", "failed"), text="The run recorded a failure or conflicting ending.")
        ])

    def test_nonzero_xcodebuild_status_prevents_completion(self):
        observation = self.event("shortcut-result", "observed")
        self.write_events(self.console, observation, self.event("flow-ended", "completed"))
        self.assertFalse(self.collect(status=65))
        self.assertEqual(self.written_events(), [
            observation, dict(self.event("flow-ended", "failed"), text="Run exited with status 65.")
        ])

    def test_interrupted_recollection_replaces_completion_without_duplicates(self):
        previous = dict(self.event("flow-ended", "completed"), run=0)
        self.output.write_text(json.dumps(previous) + "\n")
        dispatched = self.event("tap-shortcut", "tap-dispatching")
        returned = self.event("tap-shortcut", "tap-returned")
        completed = self.event("flow-ended", "completed")
        self.write_events(self.console, dispatched, returned, completed)
        self.assertTrue(self.collect())
        self.assertEqual(self.written_events(), [previous, dispatched, returned, completed])
        self.assertFalse(self.collect(status=143))
        self.assertFalse(self.collect(status=143))
        failure = dict(self.event("flow-ended", "failed"), text="Run exited with status 143.")
        self.assertEqual(self.written_events(), [previous, dispatched, returned, failure])


if __name__ == "__main__":
    unittest.main()
