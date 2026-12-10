#!/usr/bin/env python3
"""Compare the keyframe the chip shows at each song position (from test/kf_tb.v)
with the schedule tools/gen_video_rom.py planned (tools/video_keyframes.json)."""
import json, os, sys
here = os.path.dirname(os.path.abspath(__file__))
plan = json.load(open(os.path.join(here, "..", "tools", "video_keyframes.json")))["event_keyframe"]
want = {(p, n): k for p, n, k in plan}
bad = seen = 0
for line in open(sys.argv[1]):
    loop, p, n, k = (int(v) for v in line.split(","))
    if (p, n) == (0, 0):
        continue  # 1-tick phrase 0 straight after reset
    seen += 1
    if want.get((p, n)) != k:
        bad += 1
        if bad <= 10:
            print(f"loop {loop} phrase {p} note {n}: keyframe {k}, want {want.get((p, n))}")
loops = {int(l.split(",")[0]) for l in open(sys.argv[1])}
print(f"{seen} song positions over {len(loops)} passes, {bad} wrong keyframes")
print("PASS" if bad == 0 and seen > 1500 else "FAIL")
sys.exit(1 if bad else 0)
