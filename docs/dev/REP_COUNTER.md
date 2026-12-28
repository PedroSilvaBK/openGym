# Rep counter and automatic set end

Status: collecting data. The watch asks for the reps after each Done while Record motion is on;
nothing counts or ends a set by itself yet. How to record and read the data: [ml/README.md](../../ml/README.md).

## Goal

The Apple Watch counts the reps of a set and notices that the set is over, so logging takes a
glance instead of typing. Everything runs on the watch. A wrong number must be easy to see and fix,
and a set must not be ended while it is still going.

## What the first recordings showed

Nine full workouts (11.5 hours, 166 labelled sets) and quick baselines, not a finished detector:

- **Reps could not be judged.** 142 of the 143 sets tested were logged as 10 reps, so "always 10"
  scores 99 %. By eye, some of them show 8 or 12: Done had been pressed on the number on show.
  Hence the prompt with nothing filled in (`Watch/RepCountView.swift`, the `setReps` label).
- **The reps are in the signal.** They are plain to see in 6 of the 8 exercises plotted. Which
  signal shows them best (tilt, rotation, acceleration) depends on the exercise.
- **Peak counting with one setting for all exercises is not enough.** It tends to count too many,
  partly because picking up and racking the weight are inside Start to Done.
- **Set detection is promising.** Logistic regression over 6 s windows, tested on workouts it had
  not seen, found 128 of 152 sets. It ended 37 more than 3 s early, and found 42 sets that had no
  label (16 of them match sets logged without one).
- **Hard cases.** On chest dips the wrist barely moves. On one-arm exercises the watch sees one arm.
- About half of the workouts in that time have no usable recording. The cause is not known; the
  recorder has been rewritten since. Check the next ones.

## Architecture

```
Core Motion, 100 Hz
  → clean-up: down to 25 Hz, band-pass, the clearest signal
  → rep finder, with the exercise's profile
      → rep counter: once, at Done        → "9 reps?" confirm or fix
      → set-end detector: live            → "Set finished?" confirm or ignore
```

- **Exercise profile**, by catalogue id: the signal to use, the usual length of a rep, the smallest
  movement that counts. Built from counted sets; an exercise without one uses a general profile.
  The watch knows the exercise, so nothing has to recognise it.
- **One implementation.** The counting is pure Swift in `WatchCore`, with tests. The same code runs
  on the watch and, on a Mac, over the recordings. Python in `ml/` builds the profiles and reports
  the accuracy per exercise.

## Rep counter

1. Band-pass filter, then PCA to turn three axes into the main direction of movement.
2. Autocorrelation for the rhythm.
3. Peak detection, with the spacing and size from the profile.
4. Each rep compared with the exercise's typical one (dynamic time warping), so picking up and
   racking the weight are not counted.
5. A confidence score. When it is low, the watch asks with nothing filled in.

The target never decides the count. The counted and the confirmed number are stored apart, or
accepted suggestions would bring back the labels nobody counted.

One-arm exercises: count the arm with the watch, suggest the same for the other, one Start and Done
for the set. Done stays manual there at first: the watch arm stopping does not end the set.

## Set end

A small classifier gives the probability that the set is still going, about once a second:
logistic regression first, gradient-boosted trees if they are clearly better. It reads the last few
seconds: strength of movement, how rhythmic it is, wrist angle, time since the last rep. Rules on
top keep one odd second from ending a set:

- **Working**: reps keep coming.
- **Maybe finished**: no rep for about twice the usual time. Another rep goes back to Working.
- **Finished**: also a sign of stopping, such as racking the weight or lowering the arm.

The rest counts from the last rep. Start stays a tap; noticing it comes later.

## If that is not enough

A small 1D convolutional network on the raw motion that marks each rep, run with Core ML. It needs
the time of every rep (marked from the signal or video) and more data than one person's 150 sets,
which it could simply memorise. Public datasets could help, if their licences allow it.

## Judging it

- Always on whole workouts it was not tuned on, per exercise, and only against counted reps
  (`counted` in `ml/read_recording.py`).
- Rep counter: within 1 rep on at least 90 % of an exercise's sets. An exercise that misses it
  stays manual.
- Set end: early ends matter most. It only logs a set by itself once they are rare.
- The simplest method that gets there is kept.

## Steps

1. The rep prompt on the watch. (Built.)
2. One test workout: is all of the motion there, and every count?
3. 5 to 8 workouts across the usual exercises, with different reps (6, 8, 12, 15).
4. The rep finder and counter in `WatchCore`, run over the recordings on a Mac.
5. The count as a suggestion after Done; corrections improve the profiles (not on the watch itself).
6. The set end as a prompt first, by itself later.
