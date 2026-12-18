"""Read-only observer for an empty local Resolve timeline. Run with ResolvePython."""
import argparse
import json
import time
import uuid
from pathlib import Path

COMMANDS = {"key.markIn", "key.markOut", "key.marker", "key.nextFrame", "key.previousFrame"}


def clock():
    # Same boot-relative clock as DispatchTime.uptimeNanoseconds on this Mac.
    # Some Python versions use a process-relative offset for monotonic_ns().
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


def project_timeline(resolve):
    manager = resolve.GetProjectManager()
    if (manager.GetCurrentProjectLibrary() or {}).get("ProjectLibraryType") != "Local":
        raise ValueError("Choose a local project library for the test.")
    project = manager.GetCurrentProject()
    if not project or resolve.GetCurrentPage() != "edit":
        raise ValueError("Open the Edit page in a scratch project.")
    timeline = project.GetCurrentTimeline()
    if not timeline:
        raise ValueError("Create a blank timeline.")
    for category in ("video", "audio", "subtitle"):
        count = timeline.GetTrackCount(category)
        if not isinstance(count, int) or not 0 <= count <= 256:
            raise ValueError("Resolve did not report the track count.")
        for i in range(1, count + 1):
            items = timeline.GetItemListInTrack(category, i)
            if items != [] and items != {}:
                raise ValueError("The test requires an empty timeline.")
    identity = project.GetUniqueId(), timeline.GetUniqueId()
    if not all(identity):
        raise ValueError("Resolve did not identify the test project and timeline.")
    return identity, timeline


def position(timeline, fps):
    """Use Resolve's timeline rate so an arbitrary jump cannot pass a one-frame test."""
    code = timeline.GetCurrentTimecode()
    if ";" in code:
        raise ValueError("Use non-drop timecode for frame step tests.")
    hours, minutes, seconds, frames = map(int, code.split(":"))
    if not 0 <= frames < fps:
        raise ValueError("Invalid frame number.")
    return ((hours * 60 + minutes) * 60 + seconds) * fps + frames


def read(timeline, key, fps):
    if key == "key.marker":
        return frozenset(timeline.GetMarkers().keys())
    if key in ("key.markIn", "key.markOut"):
        which = "in" if key == "key.markIn" else "out"
        values = timeline.GetMarkInOut()
        return tuple((values.get(source) or {}).get(which) for source in ("video", "audio"))
    return position(timeline, fps)


def expected(key, before, after):
    if key == "key.marker":
        return before < after and len(after) == len(before) + 1
    if key in ("key.markIn", "key.markOut"):
        return any(a != b and b is not None for a, b in zip(before, after))
    return after == before + (1 if key == "key.nextFrame" else -1)


def watch(resolve, identity, stream, sink, seconds):
    """Poll rapidly only from confirmation to the first response or timeout."""
    pending = None
    marker_api = False
    until = clock() + int(seconds * 1e9)

    def verify():
        current, timeline = project_timeline(resolve)
        if current != identity:
            raise ValueError("The scratch project or timeline changed.")
        return timeline

    def record(label, sid, action, **fields):
        event = dict(event=label, sid=sid, action=action, time=clock(), **fields)
        sink.write(json.dumps(event) + "\n")
        sink.flush()
        print(label, action, flush=True)

    stream.seek(0, 2)
    print("Watching the blank Edit timeline. Press Control-C to finish.", flush=True)
    while clock() < until:
        line = stream.readline()
        if line:
            fields = line.rstrip("\n").split("\t")
            if len(fields) != 5 or fields[0] != "CJ" or fields[2] == "-":
                continue
            _, stamp, sid, stage, value = fields
            sid = str(uuid.UUID(sid))
            now = clock()
            if not 0 <= now - int(stamp) <= 2_000_000_000 and stage in ("typed", "recognized", "confirm"):
                raise ValueError("Delayed event or incompatible clock. Restart the observer before speaking.")
            if stage in ("recognized", "typed") and value in COMMANDS:
                timeline = verify()
                fps = round(float(timeline.GetSetting("timelineFrameRate")))
                before = read(timeline, value, fps)
                pending = (sid, value, before, clock() + 14_000_000_000)
                marker_api = False
                record("baseline", sid, value)
            elif stage == "preview" and pending and sid == pending[0]:
                marker_api = value == "markerAPI"
            elif stage == "down" or (stage in ("failed", "expired") and pending and sid == pending[0]):
                pending = None
            elif stage == "confirm" and pending and sid == pending[0]:
                _, key, baseline, deadline = pending
                pending = None
                if clock() > deadline:
                    record("unconfirmed", sid, key)
                    continue
                confirmed = int(stamp)
                finish = confirmed + 2_000_000_000
                while clock() <= finish:
                    begin = clock()
                    state = read(timeline, key, fps)
                    end = clock()
                    if state != baseline:
                        verify()
                        matches = expected(key, baseline, state)
                        tagged = False
                        if marker_api:
                            if key == "key.marker" and matches:
                                frame = next(iter(state - baseline))
                                marker = (timeline.GetMarkers() or {}).get(frame) or {}
                                tagged = marker.get("customData") == "CueJet.marker." + sid
                            matches = tagged
                        label = "observed" if matches else "unexpected"
                        record(label, sid, key, readStart=begin, readEnd=end, tagged=tagged)
                        break
                    time.sleep(0.0015 if end - confirmed < 180_000_000 else 0.015)
                else:
                    record("noEffect", sid, key)
            continue
        if pending and clock() > pending[3]:
            record("unconfirmed", pending[0], pending[1])
            pending = None
        time.sleep(0.0018 if pending else 0.025)


def main():
    import DaVinciResolveScript as dvr

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Verify the current timeline and exit.")
    parser.add_argument("--events", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--seconds", type=int, default=900)
    args = parser.parse_args()
    resolve = dvr.scriptapp("Resolve")
    if not resolve:
        parser.error("Local Resolve scripting is unavailable.")
    try:
        ids, _ = project_timeline(resolve)
        if args.check:
            print("Local project and empty Edit timeline verified.")
            return
        if not args.events or not args.out or args.seconds < 1:
            parser.error("Provide --events, --out and a positive duration.")
        # Require a new file. No old measurements can be mixed into this session.
        with args.events.open(encoding="utf8") as source, args.out.open("x", encoding="utf8") as output:
            watch(resolve, ids, source, output, args.seconds)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
