# Touch recordings

Each `*.dexterity-touches.jsonl` file here is replayed by `testFixtureRecordings` on every test run.
Line 1 is a header with `expected` (the trigger it must be recognized as, or `null` for "nothing").
Record real sessions with "Record touches" in the Dexterity menu, set `expected`, and commit them here.
The `example-tap4` file is synthetic and should be replaced by real recordings (step 1, issue 4).
