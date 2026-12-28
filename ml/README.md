# Set detection: training data

The goal: the Apple Watch notices that a set has ended and marks it done by itself. That needs a
model, and a model needs examples. This folder is where the examples are read (and, later, where
the detector is built and trained).

## Collecting

1. On the watch, open openGym and switch on **Record motion** (at the bottom of the start list).
   Apple Health has to be on in the iPhone app: the recording runs with its workout session.
2. Train as usual. Every set now has two taps: **Start** when you begin, **Done** when you rack
   the weight (a double tap does either on Series 9 and later). A red dot beside the clock shows
   that it records. Forgot Start? Hold the button and pick **Done without start**: the set is
   logged and just has no start label. Timed holds keep their own Start.
   After each Done the watch asks **How many reps?** with no number filled in: turn the crown (or
   tap the dash for the keypad) to what you really did, then **Save**. Not sure? **Skip**: no count
   is better than a guess. A count that differs from what Done logged corrects the logged set too.
3. When the workout ends, the watch sends the recording to the iPhone. So does pausing it, and
   going on starts another recording. A workout you discard is sent too.
4. **Phone paired with a server that has `RECORDINGS=1`** in its `.env`
   ([Self-hosting](../docs/SELF_HOSTING.md)): the phone uploads it there and keeps no copy. It lands in the
   server's data folder as `data/recordings/<your profile id>/opengym-YYYYMMDD-HHMMSS.{motion,json}`.
   Read it there, or copy that folder to `ml/recordings/`.
5. **No server, or one without `RECORDINGS=1`:** Settings → Watches → Apple Watch → **Watch
   recordings** → **Share**, then AirDrop it to your computer. Put the files in `ml/recordings/`
   (git-ignored).

Nothing leaves your own devices and server.

## The files

Two per recording, same name, roughly 20 MB per hour:

| File | What |
|---|---|
| `opengym-YYYYMMDD-HHMMSS.motion` | 100 rows per second of 14 little-endian `float32`: `t`, user acceleration `ax ay az` (g, gravity removed), gravity `gx gy gz` (g), rotation rate `rx ry rz` (rad/s), attitude quaternion `qx qy qz qw`. `t` is seconds since the recording started. |
| `opengym-YYYYMMDD-HHMMSS.json` | The manifest: columns, start and end (epoch ms), the device and which wrist, the session, `heartRate` as `[t, bpm]` pairs, and `events`, the labels. `complete` is false when the app died while recording. |

Labels in `events`: `setStart`, `setEnd`, `setReps` and `restSkip`. Each has `t` (seconds, the motion's clock)
and `at` (epoch ms, the phone's clock). The set labels name the exercise, its catalogue id `exId`
and the set number. A `setEnd` has the reps, weight or seconds logged on the watch and whether the
set had a Start (`started`); its `at` is the time openGym stores on the logged set, so it can be
matched with a backup export (unless the set was corrected later, which moves its time there).

Only a `setReps` has reps the lifter counted (`counted` in `read_recording.py`); a `setEnd`'s may be
the target it was pressed on. It has the same `at` as its `setEnd`, and what Done had logged as
`logged`. Judge a rep counter against `counted` alone.

## Reading

```
python3 -m pip install numpy
python3 ml/read_recording.py ml/recordings/*.json
```

prints each recording and its labelled sets. `load()` gives you the arrays to work with.

## What makes good data

- Many sessions beat long ones: 15 to 30 workouts across your usual exercises.
- Mark Start when the first rep begins and Done when the last one ends, not when you sit down.
- Count your reps, and vary them: a counter cannot be told from "always 10" on sets of 10.
- On one-arm exercises, count the arm with the watch: it cannot see the other one.
- Wear the watch the way you always do; the manifest records the wrist.
- Exercises where the wrist barely moves (leg press, leg extension, calf raises) will be hard for
  any detector. Record them anyway: knowing where it fails is useful too.
