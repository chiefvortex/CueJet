import contextlib
import importlib.util
import io
import json
from pathlib import Path
import unittest
from unittest.mock import Mock, patch
import uuid

path = Path(__file__).resolve().parents[1] / "Scripts" / "observe-resolve.py"
spec = importlib.util.spec_from_file_location("resolve_observer", path)
observer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(observer)


class ObservationTests(unittest.TestCase):
    def test_frame_steps_must_be_exact_even_across_a_second(self):
        timeline = Mock()
        timeline.GetCurrentTimecode.side_effect = ["01:00:00:23", "01:00:01:00", "01:00:01;00"]
        start = observer.position(timeline, 24)
        end = observer.position(timeline, 24)
        self.assertTrue(observer.expected("key.nextFrame", start, end))
        self.assertTrue(observer.expected("key.previousFrame", end, start))
        self.assertFalse(observer.expected("key.nextFrame", start, end + 1))
        self.assertFalse(observer.expected("key.previousFrame", start, end))
        with self.assertRaises(ValueError):
            observer.position(timeline, 24)

    def test_in_out_points_must_actually_change(self):
        self.assertTrue(observer.expected("key.markIn", (None, None), (0, 0)))
        self.assertFalse(observer.expected("key.markOut", (3, 3), (None, None)))
        self.assertFalse(observer.expected("key.markOut", (3, 3), (3, 3)))
        self.assertFalse(observer.expected("key.marker", {1}, {2}))
        self.assertFalse(observer.expected("key.marker", set(), {2, 3}))

    def test_ambiguous_track_query_rejects_the_timeline(self):
        resolve = Mock()
        manager = resolve.GetProjectManager.return_value
        manager.GetCurrentProjectLibrary.return_value = {"ProjectLibraryType": "Local"}
        resolve.GetCurrentPage.return_value = "edit"
        timeline = manager.GetCurrentProject.return_value.GetCurrentTimeline.return_value
        timeline.GetTrackCount.return_value = 1
        timeline.GetItemListInTrack.return_value = None
        with self.assertRaises(ValueError):
            observer.project_timeline(resolve)
        timeline.GetItemListInTrack.return_value = []
        self.assertIs(observer.project_timeline(resolve)[1], timeline)
        timeline.GetTrackCount.return_value = None
        with self.assertRaises(ValueError):
            observer.project_timeline(resolve)

    def replay(self, matching, changed=False):
        sid = str(uuid.uuid4())
        timeline = Mock()
        timeline.GetSetting.return_value = "24"
        marker = {"customData": "CueJet.marker." + (sid if matching else str(uuid.uuid4()))}
        timeline.GetMarkers.side_effect = [{}, {356: marker}, {356: marker}]
        events = Mock()
        events.readline.side_effect = [
            f"CJ\t1000000\t{sid}\trecognized\tkey.marker\n",
            f"CJ\t1000000\t{sid}\tpreview\tmarkerAPI\n",
            f"CJ\t1000000\t{sid}\tconfirm\t-\n", "",
        ]
        identity = ("project", "timeline")
        checks = [(identity, timeline), (("other", "timeline") if changed else identity, timeline)]
        sink = io.StringIO()
        ticks = iter(range(2_000_000, 1_100_000_000, 1_000_000))
        def event_clock():
            return next(ticks)
        def stop(_):
            nonlocal ticks
            ticks = iter([2_000_000_000])
        with patch.object(observer, "project_timeline", side_effect=checks), \
                patch.object(observer, "clock", side_effect=event_clock), \
                patch.object(observer.time, "sleep", side_effect=stop), \
                contextlib.redirect_stdout(io.StringIO()):
            observer.watch(Mock(), identity, events, sink, 1)
        return [json.loads(line) for line in sink.getvalue().splitlines()]

    def test_independent_read_must_match_the_marker_tag(self):
        for matches in (False, True):
            baseline, change = self.replay(matches)
            self.assertEqual(baseline["event"], "baseline")
            self.assertEqual(change["event"], "observed" if matches else "unexpected")
            self.assertEqual(change["tagged"], matches)
            self.assertGreaterEqual(change["readEnd"], change["readStart"])
            self.assertNotIn("customData", change)
        with self.assertRaises(ValueError):
            self.replay(True, changed=True)


if __name__ == "__main__":
    unittest.main()
