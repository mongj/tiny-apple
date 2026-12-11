#!/usr/bin/env python3
"""Compare the keyframe the chip shows in each video frame (log from
test/clip_tb.v) with the clip tools/gen_clip.py planned (tools/clip.json)."""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
clip = json.load(open(os.path.join(here, "..", "tools", "clip.json")))
starts, end = clip["keyframe_frames"], clip["end_frame"]
last = len(starts) - 1

bad = frames = 0
for line in open(sys.argv[1]):
    n, kf, done = (int(v) for v in line.split(","))
    frames += 1
    if n < end:
        want = (max(k for k, s in enumerate(starts) if s <= n), 0)
    else:
        want = (last, 1)  # clip over: last picture stays, done
    if (kf, done) != want:
        bad += 1
        if bad <= 10:
            print(f"video frame {n}: keyframe {kf} done {done}, want keyframe {want[0]} done {want[1]}")
print(f"{frames} video frames ({end} in the clip), {bad} wrong")
print("PASS" if bad == 0 and frames > end else "FAIL")
sys.exit(1 if bad or frames <= end else 0)
