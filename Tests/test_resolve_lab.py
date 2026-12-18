"""Test the exact packaged marker protocol without importing or writing to Resolve."""
import sys
import unittest
import uuid
from pathlib import Path
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
from ResolveMarker import MarkerLab, Refused, frame_at


class MarkerTests(unittest.TestCase):
    def setUp(self):
        self.resolve = Mock()
        self.resolve.GetCurrentPage.return_value = "edit"
        self.manager = self.resolve.GetProjectManager.return_value
        self.manager.GetCurrentProjectLibrary.return_value = {"ProjectLibraryType": "Local"}
        self.project = self.manager.GetCurrentProject.return_value
        self.project.GetName.return_value = "CueJet Voice Lab 20260101-000000"
        self.project.GetTimelineCount.return_value = 1
        self.project.GetUniqueId.return_value = "project"
        self.timeline = self.project.GetCurrentTimeline.return_value
        self.timeline.GetName.return_value = "Voice test"
        self.timeline.GetUniqueId.return_value = "timeline"
        self.timeline.GetTrackCount.return_value = 1
        self.timeline.GetItemListInTrack.return_value = []
        self.timeline.GetSetting.return_value = 24.0
        self.timeline.GetStartFrame.return_value = 86400
        self.timeline.GetStartTimecode.return_value = "01:00:00:00"
        self.timeline.GetCurrentTimecode.return_value = "01:00:14:20"
        self.timeline.GetMarkers.return_value = {}
        self.now = 1
        self.lab = MarkerLab(self.resolve, lambda: self.now)
        self.sid = str(uuid.uuid4())
        self.preview = "preview " + self.sid
        self.confirm = "confirm " + self.sid

    def blocked(self, command, reason):
        with self.assertRaisesRegex(Refused, reason):
            self.lab.handle(command)
        self.timeline.AddMarker.assert_not_called()

    def test_preview_then_one_confirmation(self):
        self.assertEqual(self.lab.handle(self.preview), "ready 356")
        self.timeline.AddMarker.assert_not_called()
        self.timeline.GetMarkers.side_effect = [{}, {356: {"customData": "CueJet.marker." + self.sid}}]
        self.now = 4_000_001
        self.assertEqual(self.lab.handle(self.confirm), "observed 4000001")
        with self.assertRaises(Refused):
            self.lab.handle(self.confirm)
        self.timeline.AddMarker.assert_called_once_with(
            356, "Blue", "CueJet test", "", 1, "CueJet.marker." + self.sid)

    def test_stale_or_reused_approval(self):
        self.blocked(self.confirm, "expired")
        self.lab.handle(self.preview)
        self.blocked("confirm " + str(uuid.uuid4()), "expired")
        self.blocked(self.confirm, "expired")
        self.lab.handle(self.preview)
        self.now += 12_000_000_000
        self.blocked(self.confirm, "expired")

    def test_recheck_each_guard_at_confirmation(self):
        for field, value, reason in [
            (self.manager.GetCurrentProjectLibrary, {"ProjectLibraryType": "Cloud"}, "scratch"),
            (self.resolve.GetCurrentPage, "color", "scratch"),
            (self.project.GetName, "Other project", "scratch"),
            (self.project.GetTimelineCount, 2, "scratch"),
            (self.timeline.GetName, "Another timeline", "scratch"),
            (self.timeline.GetTrackCount, None, "scratch"),
            (self.timeline.GetItemListInTrack, [object()], "media"),
            (self.timeline.GetItemListInTrack, None, "media"),
            (self.timeline.GetMarkers, {356: {}}, "occupied"),
            (self.timeline.GetMarkers, None, "occupied"),
            (self.timeline.GetSetting, 23.976, "rate"),
            (self.timeline.GetCurrentTimecode, "01:00:14;20", "rate"),
            (self.timeline.GetCurrentTimecode, "01:00:14:21", "changed"),
            (self.timeline.GetUniqueId, "other", "changed"),
            (self.project.GetUniqueId, "other", "changed"),
        ]:
            with self.subTest(field=field, reason=reason):
                previous = field.return_value
                self.lab.handle(self.preview)
                field.return_value = value
                self.blocked(self.confirm, reason)
                field.return_value = previous

    def test_uncertain_marker_is_not_retried(self):
        self.lab.handle(self.preview)
        self.timeline.AddMarker.return_value = True
        with self.assertRaisesRegex(Refused, "unverified"):
            self.lab.handle(self.confirm)
        with self.assertRaisesRegex(Refused, "expired"):
            self.lab.handle(self.confirm)
        self.timeline.AddMarker.assert_called_once()

    def test_frame_bounds(self):
        self.assertEqual(frame_at("00:00:59:23", 24), 1439)
        self.assertEqual(frame_at("00:01:00:00", 24), 1440)
        for code in ("00:00:00:24", "00:60:00:00", "00:00:60:00", "24:00:00:00", ""):
            with self.assertRaises(Refused):
                frame_at(code, 24)


if __name__ == "__main__":
    unittest.main()
