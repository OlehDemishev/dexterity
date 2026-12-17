#!/usr/bin/env python3
"""Tests of scripts/split-touches.py. Standard library only: python3 scripts/tests/split_touches_test.py"""

import contextlib
import importlib.util
import io
import json
import os
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("split_touches", os.path.join(HERE, "..", "split-touches.py"))
st = importlib.util.module_from_spec(spec)
spec.loader.exec_module(st)


def frame(t, *points):
    return {"timestamp": t, "touches": [{"id": i, "x": x, "y": y} for i, (x, y) in enumerate(points)]}


# Two sessions with extra empty frames around them, then one that never lifts.
FRAMES = [
    frame(0.0),
    frame(10.0, (0.123456789, 0.5)),
    frame(950.669, (0.123456789, 0.5)),  # a stale first frame: the gap must survive
    frame(950.684),
    frame(950.699),
    frame(951.0, (0.2, 0.3), (0.4, 0.3)),
    frame(951.015, (0.2, 0.31), (0.4, 0.31)),
    frame(951.03),
    frame(952.0, (0.7, 0.7)),
    frame(952.5, (0.7, 0.7)),
    frame(953.0, (0.7, 0.7)),
]


class SplitTouchesTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.recording = os.path.join(self.dir.name, "in.dexterity-touches.jsonl")
        with open(self.recording, "w") as f:
            f.write(json.dumps({"format": "dexterity-touches", "version": 1}) + "\n")
            for fr in FRAMES:
                f.write(json.dumps(fr) + "\n")
        self.out = os.path.join(self.dir.name, "out")

    def tearDown(self):
        self.dir.cleanup()

    def run_main(self, *args):
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = st.main(list(args))
        return code, stdout.getvalue(), stderr.getvalue()

    def read(self, name):
        with open(os.path.join(self.out, name)) as f:
            lines = f.read().splitlines()
        return json.loads(lines[0]), [json.loads(line) for line in lines[1:]], lines

    def test_sessions_end_at_the_first_empty_frame(self):
        sessions = st.split_sessions(FRAMES)
        self.assertEqual([len(s) for s in sessions], [3, 3, 3])
        self.assertEqual(sessions[0][-1]["touches"], [])
        self.assertTrue(sessions[2][-1]["touches"], "a session that never lifted stays open")

    def test_indices(self):
        self.assertEqual(st.parse_indices("0-2,5", 6), [0, 1, 2, 5])
        for bad in ["6", "2-1", "1,1", "0-6", "0-999999999999", "", ","]:
            with self.assertRaises(ValueError):
                st.parse_indices(bad, 6)

    def test_split_writes_fixtures(self):
        code, out, err = self.run_main(
            "split", self.recording, self.out, "--sessions", "0-1", "--name", "tap4-upper",
            "--expected", '{"trackpadTap":{"fingers":4,"zone":"upper"}}', "--note", "real fingers")
        self.assertEqual(code, 0, err)
        header, frames, lines = self.read("tap4-upper-01.dexterity-touches.jsonl")
        self.assertEqual(header, {"expected": {"trackpadTap": {"fingers": 4, "zone": "upper"}},
                                  "format": "dexterity-touches", "note": "real fingers", "version": 1})
        self.assertTrue(lines[0].startswith('{"expected":'), "sorted keys, no spaces, like Swift")
        self.assertEqual([f["timestamp"] for f in frames], [0, 940.669, 940.684], "relative, stale gap kept")
        self.assertEqual(frames[0]["touches"], [{"id": 0, "x": 0.1235, "y": 0.5}], "rounded to 4 digits")
        self.assertEqual(lines[1], '{"timestamp":0,"touches":[{"id":0,"x":0.1235,"y":0.5}]}')
        _, frames, _ = self.read("tap4-upper-02.dexterity-touches.jsonl")
        self.assertEqual([f["timestamp"] for f in frames], [0, 0.015, 0.03])

    def test_noise_and_numbering(self):
        code, _, err = self.run_main("split", self.recording, self.out, "--sessions", "1",
                                     "--name", "noise", "--expected", "null", "--first", "7")
        self.assertEqual(code, 0, err)
        header, _, _ = self.read("noise-07.dexterity-touches.jsonl")
        self.assertEqual(header, {"expected": None, "format": "dexterity-touches", "version": 1})

    def test_window_cuts_one_session(self):
        code, _, err = self.run_main("split", self.recording, self.out, "--sessions", "2", "--name", "cut",
                                     "--expected", "null", "--window", "0.4", "2")
        self.assertEqual(code, 0, err)
        _, frames, _ = self.read("cut-01.dexterity-touches.jsonl")
        self.assertEqual([f["timestamp"] for f in frames], [0, 0.5])
        self.assertTrue(frames[-1]["touches"], "ends with fingers down; the replay adds the lift")
        code, _, err = self.run_main("split", self.recording, self.out, "--sessions", "1-2", "--name", "x",
                                     "--expected", "null", "--window", "0", "1")
        self.assertEqual(code, 1)
        self.assertIn("exactly one session", err)

    def test_refuses_to_overwrite(self):
        args = ["split", self.recording, self.out, "--sessions", "0", "--name", "a", "--expected", "null"]
        self.assertEqual(self.run_main(*args)[0], 0)
        code, _, err = self.run_main(*args)
        self.assertEqual(code, 1)
        self.assertIn("exists", err)
        # A collision later in the list: nothing at all is written.
        code, _, _ = self.run_main("split", self.recording, self.out, "--sessions", "1-2", "--name", "a",
                                   "--expected", "null", "--first", "0")
        self.assertEqual(code, 1)
        self.assertEqual(os.listdir(self.out), ["a-01.dexterity-touches.jsonl"])

    def test_bad_expected_and_bad_file(self):
        code, _, _ = self.run_main("split", self.recording, self.out, "--sessions", "0", "--name", "a",
                                   "--expected", "{not json")
        self.assertEqual(code, 1)
        other = os.path.join(self.dir.name, "other.jsonl")
        with open(other, "w") as f:
            f.write('{"format":"something-else"}\n')
        self.assertEqual(self.run_main("list", other)[0], 1)

    def test_list(self):
        code, out, _ = self.run_main("list", self.recording)
        self.assertEqual(code, 0)
        lines = out.splitlines()
        self.assertEqual(len(lines), 3)
        self.assertIn("longest gap 940.669 s", lines[0])
        self.assertIn("max 2 fingers", lines[1])
        self.assertIn("(no lift)", lines[2])


# Since #53: two devices at once, each frame naming its device, fingers with size and phase.
def dframe(t, device, *points):
    return {"device": device, "timestamp": t,
            "touches": [{"id": i, "phase": "touching", "size": 0.123456, "x": x, "y": y}
                        for i, (x, y) in enumerate(points)]}


TWO_DEVICES_HEADER = {"format": "dexterity-touches", "version": 1, "devices": [
    {"id": 1, "kind": "magicTrackpad", "width": 156, "height": 110.4},
    {"id": 2, "kind": "builtInTrackpad"},
]}
TWO_DEVICES = [
    dframe(0.0, 1, (0.1, 0.1)),
    dframe(0.01, 2, (0.9, 0.9)),
    dframe(0.02, 1),               # device 1 lifts while device 2 still has a finger down
    dframe(0.03, 2, (0.9, 0.8)),
    dframe(0.04, 1, (0.2, 0.2)),   # device 1 starts again
    dframe(0.05, 2),
    dframe(0.06, 1),
]


class TwoDeviceTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.recording = os.path.join(self.dir.name, "two.dexterity-touches.jsonl")
        with open(self.recording, "w") as f:
            f.write(json.dumps(TWO_DEVICES_HEADER) + "\n")
            for fr in TWO_DEVICES:
                f.write(json.dumps(fr) + "\n")
        self.out = os.path.join(self.dir.name, "out")

    def tearDown(self):
        self.dir.cleanup()

    def test_sessions_never_mix_devices(self):
        sessions = st.split_sessions(TWO_DEVICES)
        self.assertEqual([[f["device"] for f in s] for s in sessions], [[1, 1], [2, 2, 2], [1, 1]])
        self.assertEqual([s[0]["timestamp"] for s in sessions], [0.0, 0.01, 0.04], "in the order they began")

    def test_fixture_keeps_device_size_and_phase(self):
        code = st.main(["split", self.recording, self.out, "--sessions", "1", "--name", "two",
                        "--expected", "null"])
        self.assertEqual(code, 0)
        with open(os.path.join(self.out, "two-01.dexterity-touches.jsonl")) as f:
            lines = f.read().splitlines()
        header = json.loads(lines[0])
        self.assertEqual(header["devices"], [{"id": 2, "kind": "builtInTrackpad"}], "only the session's device")
        self.assertEqual(lines[1], '{"device":2,"timestamp":0,"touches":'
                                   '[{"id":0,"phase":"touching","size":0.1235,"x":0.9,"y":0.9}]}')

    def test_fixture_keeps_the_button_state(self):
        # Since #55 a frame may say whether a mouse button was down: a click is never a 1-2 finger tap.
        frames = [dict(dframe(0.0, 1, (0.5, 0.5)), pressed=False), dict(dframe(0.01, 1, (0.5, 0.5)), pressed=True),
                  dframe(0.02, 1)]
        path = os.path.join(self.dir.name, "click.dexterity-touches.jsonl")
        with open(path, "w") as f:
            f.write(json.dumps(TWO_DEVICES_HEADER) + "\n")
            for fr in frames:
                f.write(json.dumps(fr) + "\n")
        self.assertEqual(st.main(["split", path, self.out, "--sessions", "0", "--name", "click", "--expected", "null"]), 0)
        with open(os.path.join(self.out, "click-01.dexterity-touches.jsonl")) as f:
            lines = [json.loads(line) for line in f.read().splitlines()[1:]]
        self.assertEqual([frame.get("pressed") for frame in lines], [False, True, None])

    def test_pairs_write_a_session_and_the_next_in_one_file(self):
        frames = [dframe(0.0, 1, (0.5, 0.5)), dframe(0.05, 1), dframe(0.2, 1, (0.5, 0.5)), dframe(0.26, 1),
                  dframe(1.0, 2, (0.1, 0.1)), dframe(1.05, 2)]
        path = os.path.join(self.dir.name, "double.dexterity-touches.jsonl")
        with open(path, "w") as f:
            f.write(json.dumps(TWO_DEVICES_HEADER) + "\n")
            for fr in frames:
                f.write(json.dumps(fr) + "\n")
        expected = '{"trackpadDoubleTap":{"fingers":1}}'
        self.assertEqual(st.main(["split", path, self.out, "--sessions", "0", "--pairs", "--name", "double",
                                  "--expected", expected]), 0)
        with open(os.path.join(self.out, "double-01.dexterity-touches.jsonl")) as f:
            lines = [json.loads(line) for line in f.read().splitlines()]
        self.assertEqual(lines[0]["expected"], json.loads(expected))
        self.assertEqual([frame["timestamp"] for frame in lines[1:]], [0, 0.05, 0.2, 0.26], "the gap is kept")
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            self.assertEqual(st.main(["split", path, self.out, "--sessions", "1", "--pairs", "--name", "x",
                                      "--expected", "null"]), 1)
            self.assertEqual(st.main(["split", path, self.out, "--sessions", "2", "--pairs", "--name", "y",
                                      "--expected", "null"]), 1)
        self.assertIn("different devices", stderr.getvalue())
        self.assertIn("no next session", stderr.getvalue())

    def test_list_names_the_device(self):
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            self.assertEqual(st.main(["list", self.recording]), 0)
        lines = stdout.getvalue().splitlines()
        self.assertIn("device 1 (magicTrackpad)", lines[0])
        self.assertIn("device 2 (builtInTrackpad)", lines[1])


if __name__ == "__main__":
    unittest.main()
