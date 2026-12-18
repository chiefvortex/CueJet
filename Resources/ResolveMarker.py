"""Private, line-oriented ResolvePython helper for the opt-in, marker-only lab."""
import re
import sys
import time
import uuid
from dataclasses import dataclass


def clock():
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


class Refused(Exception):
    pass


def require(allowed, reason="scratch"):
    if not allowed:
        raise Refused(reason)


def frame_at(code, fps):
    # Refuse drop-frame and fractional projects. This lab only targets an empty test timeline.
    require(re.fullmatch(r"\d{2}:\d{2}:\d{2}:\d{2}", code) is not None, "rate")
    hours, minutes, seconds, frames = map(int, code.split(":"))
    require(hours < 24 and minutes < 60 and seconds < 60 and frames < fps, "rate")
    return ((hours * 60 + minutes) * 60 + seconds) * fps + frames


@dataclass(frozen=True)
class Target:
    project: str
    timeline: str
    start: int
    fps: int
    frame: int


def snapshot(resolve):
    manager = resolve.GetProjectManager()
    require((manager.GetCurrentProjectLibrary() or {}).get("ProjectLibraryType") == "Local")
    require(resolve.GetCurrentPage() == "edit")
    project = manager.GetCurrentProject()
    require(project and re.fullmatch(r"CueJet Voice Lab(?: \d{8}-\d{6})?", project.GetName()))
    require(project.GetTimelineCount() == 1)
    timeline = project.GetCurrentTimeline()
    require(timeline and timeline.GetName() == "Voice test")
    for kind in ("video", "audio", "subtitle"):
        count = timeline.GetTrackCount(kind)
        require(isinstance(count, int) and 0 <= count <= 32)
        for track in range(1, count + 1):
            items = timeline.GetItemListInTrack(kind, track)
            require(items == [] or items == {}, "media")
    rate = float(timeline.GetSetting("timelineFrameRate"))
    require(rate in (24, 25, 30, 48, 50, 60), "rate")
    fps = int(rate)
    start = timeline.GetStartFrame()
    require(start == frame_at(timeline.GetStartTimecode(), fps), "rate")
    frame = frame_at(timeline.GetCurrentTimecode(), fps) - start
    require(frame >= 0, "rate")
    markers = timeline.GetMarkers()
    require(isinstance(markers, dict) and frame not in markers, "occupied")
    target = Target(project.GetUniqueId(), timeline.GetUniqueId(), start, fps, frame)
    require(target.project and target.timeline)
    return target, timeline


class MarkerLab:
    def __init__(self, resolve, now=clock):
        self.resolve = resolve
        self.now = now
        self.pending = None

    def handle(self, request):
        previous, self.pending = self.pending, None
        action, raw = request.strip().split()
        sid = str(uuid.UUID(raw))
        require(action in ("preview", "confirm"), "protocol")
        if action == "preview":
            target, _ = snapshot(self.resolve)
            self.pending = sid, target, self.now()
            return f"ready {target.frame}"
        require(previous and previous[0] == sid, "expired")
        target, timeline = snapshot(self.resolve)
        require(target == previous[1], "changed")
        sent = self.now()
        require(0 <= sent - previous[2] < 12_000_000_000, "expired")
        guard = "CueJet.marker." + sid
        require(timeline.AddMarker(target.frame, "Blue", "CueJet test", "", 1, guard), "declined")
        entry = (timeline.GetMarkers() or {}).get(target.frame) or {}
        # If this read fails the marker may still exist. Do not automatically retry a write.
        require(entry.get("customData") == guard, "unverified")
        return f"observed {sent}"


def main():
    import DaVinciResolveScript as dvr
    resolve = dvr.scriptapp("Resolve")
    if not resolve:
        print("error unavailable", flush=True)
        return 1
    if sys.argv[1:] == ["--check"]:
        try:
            snapshot(resolve)
        except Refused as err:
            print("error", str(err))
            return 1
        print("Eligible blank marker lab.")
        return 0
    if sys.argv[1:] != ["--stdio"]:
        return 2
    lab = MarkerLab(resolve)
    print("ready 0", flush=True)
    for line in sys.stdin:
        try:
            result = lab.handle(line)
        except Refused as err:
            result = "error " + str(err)
        except Exception:
            result = "error unavailable"
        print(result, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
