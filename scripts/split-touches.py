#!/usr/bin/env python3
"""Split a touch recording into one fixture file per touch session (ADR-0007, issue #4).

"Record touches" in the Dexterity menu writes one .dexterity-touches.jsonl file for everything done
while recording. A test fixture holds one touch session: first finger down to all fingers up. This
script cuts a recording at the frames with no touches and writes the sessions you pick as fixtures.

  # 1. See the sessions: index, frames, duration, fingers, how far the fingers moved.
  scripts/split-touches.py list ~/Library/Application\\ Support/Dexterity/recordings/FILE.dexterity-touches.jsonl

  # 2. Write sessions 0-23 as tap4-upper-01 ... tap4-upper-24.
  scripts/split-touches.py split FILE Kit/Tests/DexterityCoreTests/Fixtures/touches \\
      --sessions 0-23 --name tap4-upper \\
      --expected '{"trackpadTap":{"fingers":4,"zone":"upper"}}' \\
      --note "Magic Trackpad, real fingers: 4-finger tap on the upper part"

  # Noise must fire nothing: --expected null.
  # --pairs writes each listed session together with the next one into one file: a double tap (#55).
  # --window START END keeps only the frames START <= t < END seconds into one long session
  # (a file that ends with fingers down is replayed with a lift).

Each fixture: line 1 the header {"expected", "format", "note", "version"}, then the frames with
timestamps relative to the session's first frame and coordinates rounded to --digits (default 4).

Recordings made since #53 name each frame's device ("device") and describe the devices in the header
("devices": kind and surface size only). A session is one device's: frames of two trackpads used at once
are never mixed. A fixture keeps its device and the finger's "size" (rounded) and "phase", and since #55
the frame's "pressed" (was a mouse button down: a physical click).
Standard library only.
"""

import argparse
import json
import os
import sys

FORMAT = "dexterity-touches"
SUFFIX = ".dexterity-touches.jsonl"


def read_recording(path):
    """Returns (header, frames). Raises ValueError if the file is not a touch recording."""
    with open(path, encoding="utf-8") as f:
        lines = [line for line in f.read().splitlines() if line.strip()]
    if not lines:
        raise ValueError(f"{path}: empty file")
    header = json.loads(lines[0])
    if not isinstance(header, dict) or header.get("format") != FORMAT:
        raise ValueError(f"{path}: not a {FORMAT} file")
    return header, [json.loads(line) for line in lines[1:]]


def split_sessions(frames):
    """Cuts frames into touch sessions, one device at a time. A session is the frames of one device with
    fingers plus the empty frame that ends it. Empty frames between sessions are dropped; a last session
    that never lifted stays open. Sessions are in the order they began. Frames without "device" (made
    before #53) are one device."""
    sessions, current, started = [], {}, {}
    for index, frame in enumerate(frames):
        device = frame.get("device")
        if frame["touches"]:
            if device not in current:
                current[device], started[device] = [], index
            current[device].append(frame)
        elif device in current:
            current[device].append(frame)
            sessions.append((started.pop(device), current.pop(device)))
    sessions += [(started[device], session) for device, session in current.items()]
    return [session for _, session in sorted(sessions, key=lambda pair: pair[0])]


def parse_indices(spec, count):
    """'0-3,7' -> [0, 1, 2, 3, 7]. Every index must exist."""
    indices = []
    for part in spec.split(","):
        part = part.strip()
        if not part:
            continue
        if "-" in part:
            first, last = (int(v) for v in part.split("-", 1))
            if last < first:
                raise ValueError(f"bad range {part}")
            if last >= count:
                raise ValueError(f"session {last} does not exist (there are {count}, counted from 0)")
            indices.extend(range(first, last + 1))
        else:
            indices.append(int(part))
    for index in indices:
        if not 0 <= index < count:
            raise ValueError(f"session {index} does not exist (there are {count}, counted from 0)")
    if not indices:
        raise ValueError("no sessions selected")
    if len(set(indices)) != len(indices):
        raise ValueError("a session is listed twice")
    return indices


def pair(sessions, index):
    """Session INDEX and the next one as one fixture: both taps of a double tap (#55). They must be the
    same device's, and the first must have lifted."""
    if index + 1 >= len(sessions):
        raise ValueError(f"session {index} has no next session to pair it with")
    first, second = sessions[index], sessions[index + 1]
    if first[-1]["touches"]:
        raise ValueError(f"session {index} never lifted")
    if first[0].get("device") != second[0].get("device"):
        raise ValueError(f"sessions {index} and {index + 1} are on different devices")
    return first + second


def window(session, start, end):
    """The frames START <= t < END seconds after the session's first frame."""
    origin = session[0]["timestamp"]
    picked = [f for f in session if start <= f["timestamp"] - origin < end]
    if not picked or not picked[0]["touches"]:
        raise ValueError(f"no frames with fingers in {start}-{end} s")
    return picked


def normalize(session, digits):
    """Timestamps relative to the first frame (a stale gap stays as it is), coordinates and contact size
    rounded; the frame's device and button state and the finger's phase kept if the recording has them."""
    origin = session[0]["timestamp"]
    out = []
    for frame in session:
        touches = []
        for t in frame["touches"]:
            touch = {"id": t["id"], "x": round(t["x"], digits), "y": round(t["y"], digits)}
            if t.get("size") is not None:
                touch["size"] = round(t["size"], digits)
            if t.get("phase") is not None:
                touch["phase"] = t["phase"]
            touches.append(touch)
        normalized = {"timestamp": round(frame["timestamp"] - origin, 6), "touches": touches}
        if frame.get("device") is not None:
            normalized["device"] = frame["device"]
        if frame.get("pressed") is not None:
            normalized["pressed"] = frame["pressed"]
        out.append(normalized)
    return out


def session_devices(header, session):
    """What the recording's header says about the session's device, or None (made before #53)."""
    ids = {frame.get("device") for frame in session} - {None}
    described = [d for d in header.get("devices") or [] if d.get("id") in ids]
    return described or None


def dumps(value):
    # The same shape Swift's JSONEncoder writes with .sortedKeys; whole numbers stay whole.
    def clean(v):
        if isinstance(v, float) and v.is_integer():
            return int(v)
        if isinstance(v, dict):
            return {k: clean(x) for k, x in v.items()}
        if isinstance(v, list):
            return [clean(x) for x in v]
        return v
    return json.dumps(clean(value), sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def fixture_text(frames, expected, note, devices=None):
    header = {"expected": expected, "format": FORMAT, "note": note, "version": 1}
    if note is None:
        del header["note"]
    if devices:
        header["devices"] = devices
    return "\n".join([dumps(header)] + [dumps(f) for f in frames]) + "\n"


def centroid(frame):
    t = frame["touches"]
    return (sum(p["x"] for p in t) / len(t), sum(p["y"] for p in t) / len(t))


def describe(index, session, header=None):
    down = [f for f in session if f["touches"]]
    fingers = max(len(f["touches"]) for f in down)
    duration = session[-1]["timestamp"] - session[0]["timestamp"]
    gaps = [b["timestamp"] - a["timestamp"] for a, b in zip(session, session[1:])]
    (x0, y0), (x1, y1) = centroid(down[0]), centroid(down[-1])
    lifted = "" if not session[-1]["touches"] else "  (no lift)"
    devices = session_devices(header or {}, session)
    device = session[0].get("device")
    on = ""
    if device is not None:
        on = f"  device {device}" + (f" ({devices[0].get('kind', 'unknown')})" if devices else "")
    return (f"{index:4d}  {len(session):5d} frames  {duration:8.3f} s  max {fingers} fingers  "
            f"moved dx {x1 - x0:+.3f} dy {y1 - y0:+.3f}  longest gap {max(gaps, default=0):.3f} s{on}{lifted}")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    p_list = sub.add_parser("list", help="print one line per touch session")
    p_list.add_argument("recording")
    p_split = sub.add_parser("split", help="write sessions as fixture files")
    p_split.add_argument("recording")
    p_split.add_argument("outdir")
    p_split.add_argument("--sessions", required=True, help="indices from 'list', e.g. 0-23,25")
    p_split.add_argument("--name", required=True, help="file name prefix, e.g. tap4-upper")
    p_split.add_argument("--expected", required=True, help="trigger JSON, or null for noise")
    p_split.add_argument("--note", help="short note for the header")
    p_split.add_argument("--first", type=int, default=1, help="number of the first file (default 1)")
    p_split.add_argument("--digits", type=int, default=4, help="round coordinates (default 4)")
    p_split.add_argument("--window", type=float, nargs=2, metavar=("START", "END"),
                         help="only these seconds of one session")
    p_split.add_argument("--pairs", action="store_true",
                         help="each listed session together with the next one in one file (double taps)")
    args = parser.parse_args(argv)

    try:
        header, frames = read_recording(args.recording)
        sessions = split_sessions(frames)
        if args.command == "list":
            for index, session in enumerate(sessions):
                print(describe(index, session, header))
            return 0

        expected = json.loads(args.expected)
        indices = parse_indices(args.sessions, len(sessions))
        if args.window and len(indices) != 1:
            raise ValueError("--window needs exactly one session")
        if args.window and args.pairs:
            raise ValueError("--window and --pairs do not go together")
        # Everything is checked before the first file is written.
        outputs = []
        for number, index in enumerate(indices, start=args.first):
            session = pair(sessions, index) if args.pairs else sessions[index]
            if args.window:
                session = window(session, *args.window)
            path = os.path.join(args.outdir, f"{args.name}-{number:02d}{SUFFIX}")
            if os.path.exists(path):
                raise ValueError(f"{path} exists; pick another --name or --first")
            devices = session_devices(header, session)
            outputs.append((index, path, fixture_text(normalize(session, args.digits), expected, args.note, devices)))
        os.makedirs(args.outdir, exist_ok=True)
        for index, path, text in outputs:
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
            print(f"session {index} -> {path}")
    except (OSError, ValueError) as error:
        print(f"split-touches: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
