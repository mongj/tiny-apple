#!/usr/bin/env python3
"""Generate the chip's clip: the keyframe pictures, when each is shown, and
the part of the song that plays alongside them.

The clip runs from --start to --end seconds (to the nearest video frame). It is cut into --keyframes runs of video frames, and each
run shows one picture of 20x15 cells, drawn by the chip with Scale2x/EPX as
40x30 dots of 16x16 px. What is minimised is the error against the source:
the fraction of the 640x480 screen where the chip's picture differs from the
80x60 source frame (each source pixel covers 8x8 screen pixels), summed over
every video frame of the clip.

  1. Runs: dynamic programming over all ways to cut the clip into K runs,
     each run costed with the cell-majority picture of its frames. A run is
     allowed only if none of its frames differs from that picture on more
     than --threshold of the screen, so the worst frame is capped as well
     as the mean minimised. Steps 2 and 3 keep the cap.
  2. Pictures: each cell of each picture is flipped wherever that lowers the
     run's error through EPX (EPX makes cells interact) by more than --margin
     (in dot-frames), until no flip helps. Small flips buy little error and
     make the pictures harder to store: at the same gate count, a margin
     with more keyframes beats every flip with fewer.
  3. Boundaries: each boundary between two runs moves to where the two
     (fixed) pictures fit best; then 2 again, until nothing changes.
--trigger T replaces steps 1 and 3 with the classic rule, for comparison: a
new keyframe whenever the picture changes on more than T of the screen.

The song: reset loads the original player's whole state at the clip's start,
which may be in the middle of a note (note SONG_NOTE0 of phrase "0", which
is absolute phrase base, and the SONG_*0 register values), so from the first
tick the chip plays exactly what the original plays from there. Chip song
tick c is original tick song_start_tick + c.

Writes:
  tools/video_rom_table.v  keyframe pictures and how many video frames each is
                    held, as readable tables; tools/optimize_rom.py turns them
                    into the gate-level src/video_rom.v the chip is built from
  src/song_rom.v    the song tables, cut down to the phrases and notes the clip plays
  tools/clip.json   the clip (pictures, holds, end, error), for tests and previews
  docs/preview.gif  the clip in real time: source (left) and chip (right)
  docs/keyframes.png  every keyframe as the chip draws it

Timing: one video frame is two VGA frames = 1050 lines = 400 song ticks, so
the clip runs from source frame round(30 * --start) to round(30 * --end) and
the song from tick 400 times the first frame, exactly in step.

Needs iverilog (to read the full song tables in tools/song_rom_full.v).

    python3 tools/gen_clip.py --frames badapple80x60.bin --start 55 --end 70 --keyframes 128 --margin 1000 --threshold 0.14
"""
import argparse
import json
import os
import re
import subprocess
import tempfile

import numpy as np

from gen_video_rom import HERE, ROOT, VIDEO_FPS, load_frames, scale2x

W, H = 20, 15            # stored cells; the chip draws 2W x 2H dots
ROW_BITS = max(1, (H - 1).bit_length())
TICKS_PER_FRAME = 400


# ------------------------------------------------------------------ song --
def full_song_tables():
    """Evaluate every entry of the four song ROMs in tools/song_rom_full.v."""
    tb = r"""
module dump;
  reg [7:0] a8; reg [5:0] a6; reg [1:0] a2;
  wire [4:0] ph; wire [6:0] nt; wire [7:0] fq; wire [10:0] ln;
  song_phrase_rom p(.a(a8), .d(ph));
  song_note_rom   n(.a(a8), .d(nt));
  song_freq_rom   f(.a(a6), .d(fq));
  song_len_rom    l(.a(a2), .d(ln));
  integer i;
  initial begin
    for (i = 0; i < 256; i = i + 1) begin a8 = i; #1 $display("P %0d %0d", i, ph); $display("N %0d %0d", i, nt); end
    for (i = 0; i < 64; i = i + 1)  begin a6 = i; #1 $display("F %0d %0d", i, fq); end
    for (i = 0; i < 4; i = i + 1)   begin a2 = i; #1 $display("L %0d %0d", i, ln); end
  end
endmodule
"""
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "dump.v")
        exe = os.path.join(d, "dump.vvp")
        open(src, "w").write(tb)
        subprocess.run(["iverilog", "-g2005", "-o", exe, src, os.path.join(HERE, "song_rom_full.v")], check=True)
        out = subprocess.run(["vvp", exe], check=True, capture_output=True, text=True).stdout
    t = {"P": {}, "N": {}, "F": {}, "L": {}}
    for line in out.splitlines():
        k, a, v = line.split()
        t[k][int(a)] = int(v)
    return t


def load_positions():
    """(phrase, note, start tick) of every song position, from tools/song_notes.csv."""
    ev = []
    for line in open(os.path.join(HERE, "song_notes.csv")):
        if line.startswith("#") or not line.strip():
            continue
        ev.append(tuple(int(v) for v in line.split(",")))
    return ev


def song_state(tick):
    """The original player's state after tick song ticks, timed as test/song_tb.v
    times its reference (src/song.v with the full tables is that player)."""
    tb = r"""
module state;
  reg clk = 1'b0, rst = 1'b1;
  always #5 clk = ~clk;
  wire speaker; wire [7:0] phrase; wire [2:0] note;
  bad_apple_song #(.PHRASE_BITS(8)) p (.clk(clk), .rst(rst), .ce(1'b1), .speaker(speaker), .phrase(phrase), .note(note));
  integer i;
  initial begin
    repeat (3) @(posedge clk);
    #1 rst = 1'b0;
    for (i = 0; i < %d; i = i + 1) @(posedge clk);
    #1 $display("%%0d %%0d %%0d %%0d %%0d %%0d", phrase, note, p.cycle, p.ticks, p.counter, speaker);
    $finish;
  end
endmodule
""" % tick
    with tempfile.TemporaryDirectory() as d:
        src, exe = os.path.join(d, "state.v"), os.path.join(d, "state.vvp")
        open(src, "w").write(tb)
        subprocess.run(["iverilog", "-g2005", "-o", exe, src, os.path.join(ROOT, "src", "song.v"),
                        os.path.join(HERE, "song_rom_full.v")], check=True)
        out = subprocess.run(["vvp", exe], check=True, capture_output=True, text=True).stdout
    phrase, note, cycle, ticks, counter, speaker = (int(v) for v in out.split()[:6])
    return {"phrase": phrase, "note": note, "SONG_CYCLE0": cycle, "SONG_TICKS0": ticks,
            "SONG_COUNTER0": counter, "SONG_SPEAKER0": speaker}


def write_song_rom(path, tables, first, end_tick):
    """The song tables restricted to the positions from index first (the reset
    position) up to the last that starts before original tick end_tick."""
    ev = load_positions()
    pos = [(p, n) for p, n, t in ev[first:] if t < end_tick]
    base = pos[0][0]
    rel = [(p - base, n) for p, n in pos]
    last_phrase = max(p for p, _ in rel)
    pw = max(1, last_phrase.bit_length())
    codes = {p: tables["P"][p + base] for p in range(last_phrase + 1)}
    notes = sorted({(codes[p] << 3) | n for p, n in rel})
    # freq ROM address {code[4], is_highkey, tone[3:0]}; is_highkey: absolute phrase >= 129
    freqs = sorted({(((codes[p] << 3 | n) >> 7) << 5) | (int(p + base >= 129) << 4)
                    | (tables["N"][codes[p] << 3 | n] & 0xF) for p, n in rel})

    L = ["// Generated by tools/gen_clip.py from tools/song_rom_full.v - do not edit by hand.",
         f"// The song tables cut down to the clip: phrases {base}..{base + last_phrase} (here 0..{last_phrase}),",
         f"// the {len(notes)} notes that start between original song ticks {ev[first][2]} and {end_tick}.",
         "// Entries the clip never reads are x (don't care), which lets synthesis share more logic.",
         "// Tables: shadow1229/tt03-bad-apple via pcider/tt-bad-apple-art (Apache-2.0).",
         "",
         "`default_nettype none",
         "",
         f"// phrase - {base} -> phrase code",
         "module song_phrase_rom (",
         f"    input  wire [{pw - 1}:0] a,",
         "    output reg  [4:0] d",
         ");",
         "  always @(*) begin",
         "    case (a)"]
    for p in range(last_phrase + 1):
        L.append(f"      {pw}'d{p}: d = 5'd{codes[p]};")
    L += ["      default: d = 5'bx;", "    endcase", "  end", "endmodule", "",
          "// {phrase code, note index} -> {last note, length code, tone}",
          "module song_note_rom (",
          "    input  wire [7:0] a,",
          "    output reg  [6:0] d",
          ");",
          "  always @(*) begin",
          "    case (a)"]
    for a in notes:
        L.append(f"      8'd{a}: d = 7'd{tables['N'][a]};")
    L += ["      default: d = 7'bx;", "    endcase", "  end", "endmodule", "",
          "// {code[4], high key, tone} -> square-wave divider",
          "module song_freq_rom (",
          "    input  wire [5:0] a,",
          "    output reg  [7:0] d",
          ");",
          "  always @(*) begin",
          "    case (a)"]
    for a in freqs:
        L.append(f"      6'd{a}: d = 8'd{tables['F'][a]};")
    L += ["      default: d = 8'bx;", "    endcase", "  end", "endmodule", "",
          "// note length code -> LFSR seed",
          "module song_len_rom (",
          "    input  wire [1:0] a,",
          "    output reg  [10:0] d",
          ");",
          "  always @(*) begin",
          "    case (a)"]
    for a in range(4):
        L.append(f"      2'd{a}: d = 11'd{tables['L'][a]};")
    L += ["      default: d = 11'd0;", "    endcase", "  end", "endmodule", "", "`default_nettype wire", ""]
    open(path, "w").write("\n".join(L))
    return {"PHRASE_BITS": pw, "SONG_NOTE0": pos[0][1], "HIGHKEY_FROM": 129 - base}, base, last_phrase, len(notes)


def check_params(want):
    """src/project.v states the clip's song position and counter widths by
    hand; they must match the generated tables."""
    src = open(os.path.join(ROOT, "src", "project.v")).read()
    bad = []
    for k, v in want.items():
        m = re.search(rf"localparam\s+{k}\s*=\s*(\d+)", src)
        if not m or int(m.group(1)) != v:
            bad.append(f"  localparam {k} = {v};  (found {m.group(1) if m else 'none'})")
    if bad:
        raise SystemExit("set in src/project.v:\n" + "\n".join(bad))


# ----------------------------------------------------------------- video --
def overlap(n_src, n_dot, length):
    """A[d, s]: fraction of dot d (1-D) covered by source pixel s."""
    A = np.zeros((n_dot, n_src))
    for d in range(n_dot):
        a, b = d * length / n_dot, (d + 1) * length / n_dot
        for s in range(n_src):
            lo, hi = max(a, s * length / n_src), min(b, (s + 1) * length / n_src)
            if hi > lo:
                A[d, s] = (hi - lo) * n_dot / length
    return A


def dot_white(frames):
    """Fraction of each chip dot (2W x 2H) that is white in each source frame."""
    Ay = overlap(frames.shape[1], 2 * H, 480)
    Ax = overlap(frames.shape[2], 2 * W, 640)
    return np.einsum("ys,fst,xt->fyx", Ay, frames.astype(float), Ax)


def run_cost(dots, S, n):
    """Screen area (in dots) wrong over a run of n frames whose summed whiteness is S."""
    return np.where(dots == 1, n - S, S).sum(axis=(-1, -2))


def majority(S, n):
    """Cells lit where at least half of their four dots are white over the run."""
    c = S.reshape(S.shape[:-2] + (H, 2, W, 2)).sum(axis=(-3, -1))
    return (2 * c >= 4 * n).astype(np.uint8)


def cut(P, K, cap):
    """Step 1: the K runs with the least total error (majority pictures), among
    those where no frame is more than cap dots off its picture."""
    nF = len(P)
    flat = P.reshape(nF, -1)
    cum = np.concatenate([np.zeros((1,) + P.shape[1:]), np.cumsum(P, 0)])
    C = np.full((nF + 1, nF + 1), np.inf)
    for i in range(nF):
        S = cum[i + 1:] - cum[i]
        n = np.arange(1, nF - i + 1)[:, None, None]
        dots = np.stack([scale2x(c) for c in majority(S, n)])
        # E[j, f]: dots wrong in frame i+f under the picture of run i..i+j
        D = dots.reshape(nF - i, -1).astype(float)
        E = flat[i:].sum(1)[None] + D @ (1 - 2 * flat[i:]).T
        worst = np.where(np.tril(np.ones_like(E, bool)), E, 0).max(1)
        C[i, i + 1:] = np.where(worst <= cap, run_cost(dots, S, n), np.inf)
    best = np.zeros(nF + 1) + np.inf
    best[0] = 0
    args = []
    for _ in range(K):
        tot = best[:, None] + C
        args.append(tot.argmin(0))
        best = tot.min(0)
    if not np.isfinite(best[nF]):
        raise SystemExit(f"{K} keyframes cannot keep every frame within the threshold; raise one of them")
    b = [nF]
    for arg in reversed(args):
        b.append(int(arg[b[-1]]))
    return b[::-1]


def refine(c, Pr, margin, cap):
    """Step 2: flip single cells while that lowers the run's error by more than
    margin and keeps every frame of the run within cap."""
    c = c.copy()
    e = run_cost(scale2x(c)[None], Pr, 1).sum()
    better = True
    while better:
        better = False
        for y in range(H):
            for x in range(W):
                c[y, x] ^= 1
                f = run_cost(scale2x(c)[None], Pr, 1)
                if f.sum() < e - margin and f.max() <= cap:
                    e, better = f.sum(), True
                else:
                    c[y, x] ^= 1
    return c


def choose(P, K, margin, threshold):
    """Runs (as boundaries b[0]=0 .. b[K]=len(P)) and their pictures."""
    cap = threshold * P[0].size
    b = cut(P, K, cap)
    cells = [majority(P[a:e].sum(0), e - a) for a, e in zip(b[:-1], b[1:])]
    while True:
        cells = [refine(c, P[a:e], margin, cap) for c, a, e in zip(cells, b[:-1], b[1:])]
        dots = [scale2x(c) for c in cells]
        moved = False
        for k in range(1, K):  # step 3
            lo, hi = b[k - 1] + 1, b[k + 1] - 1
            fa = run_cost(dots[k - 1][None], P[lo:hi + 1], 1)   # per-frame cost, picture k-1
            fb = run_cost(dots[k][None], P[lo:hi + 1], 1)       # picture k
            # boundary at s: frames lo-1..s-1 show k-1, s..hi show k; both within cap
            tot = [fa[:s - lo].sum() + fb[s - lo:].sum()
                   if fa[:s - lo].max(initial=0) <= cap and fb[s - lo:].max() <= cap else np.inf
                   for s in range(lo, hi + 1)]
            s = lo + int(np.argmin(tot))
            if tot[s - lo] < tot[b[k] - lo] - 1e-9:
                b[k], moved = s, True
        if not moved:
            return b, cells


def trigger_cuts(P, t):
    """The classic alternative to step 1: a new keyframe whenever a frame's own
    picture differs from the current keyframe's on more than t of the dots."""
    nF = len(P)
    D = np.stack([scale2x(c) for c in majority(P, 1)]).reshape(nF, -1)
    b, ref = [0], D[0]
    for i in range(1, nF):
        if np.count_nonzero(D[i] != ref) > t * D.shape[1]:
            b.append(i)
            ref = D[i]
    return b + [nF]


def errors(P, b, cells):
    """Per-frame fraction of the screen that differs from the source."""
    e = [run_cost(scale2x(c)[None], P[a:z], 1) for c, a, z in zip(cells, b[:-1], b[1:])]
    return np.concatenate(e) / (4 * W * H)


def write_video_rom(path, cells, holds, info):
    n = len(cells)
    KF_BITS = max(1, (n - 1).bit_length())
    HOLD_BITS = max(1, (max(holds) - 1).bit_length())
    L = ["/*",
         " * Generated by tools/gen_clip.py - do not edit by hand. The chip uses the",
         " * gate-level form of these tables, src/video_rom.v, made by tools/optimize_rom.py.",
         f" * {n} keyframes of {W}x{H} cells (Scale2x -> {2 * W}x{2 * H} dots), {info}.",
         " * Source frames: shadow1229/tt07-vga-player (Bad Apple!! PV by Anira).",
         " * SPDX-License-Identifier: Apache-2.0",
         " */",
         "",
         "`default_nettype none",
         "",
         "// How long keyframe k is shown: hold + 1 video frames (1/30 s each). last: no keyframe follows.",
         "module video_hold (",
         f"    input  wire [{KF_BITS - 1}:0] k,",
         f"    output reg  [{HOLD_BITS - 1}:0] hold,",
         "    output wire       last",
         ");",
         f"  assign last = (k == {KF_BITS}'d{n - 1});",
         "  always @(*) begin",
         "    case (k)"]
    for k, h in enumerate(holds):
        L.append(f"      {KF_BITS}'d{k}: hold = {HOLD_BITS}'d{h - 1};")
    L += [f"      default: hold = {HOLD_BITS}'bx;  // never addressed: the counter stops at the last keyframe",
          "    endcase", "  end", "endmodule", "",
          f"// Keyframe rows: bit i is cell column i, 1 = white. Rows {H} and up and keyframes",
          "// past the last are never addressed: x (don't care) lets synthesis share more logic.",
          "module video_rom (",
          f"    input  wire [{KF_BITS - 1}:0] k,",
          f"    input  wire [{ROW_BITS - 1}:0]  row,",
          f"    output reg  [{W - 1}:0] bits",
          ");",
          "  always @(*) begin",
          "    case ({k, row})"]
    for k, c in enumerate(cells):
        for y in range(H):
            v = int("".join(str(int(x)) for x in c[y][::-1]), 2)
            L.append(f"      {{{KF_BITS}'d{k}, {ROW_BITS}'d{y}}}: bits = {W}'h{v:0{(W + 3) // 4}x};")
    L += [f"      default: bits = {W}'b{'x' * W};", "    endcase", "  end", "endmodule", "",
          "`default_nettype wire", ""]
    open(path, "w").write("\n".join(L))
    return KF_BITS, HOLD_BITS


def write_sheet(path, cells):
    from PIL import Image
    cols = 8
    rows = (len(cells) + cols - 1) // cols
    ch, cw = 2 * H + 2, 2 * W + 2
    sheet = np.full((rows * ch, cols * cw), 128, np.uint8)
    for i, c in enumerate(cells):
        y, x = divmod(i, cols)
        sheet[y * ch + 1:y * ch + ch - 1, x * cw + 1:x * cw + cw - 1] = scale2x(c) * 255
    Image.fromarray(sheet).resize((sheet.shape[1] * 3, sheet.shape[0] * 3), Image.NEAREST).save(path)


def render_gif(path, frames, b, cells, step=2):
    """Real-time GIF: source (left) and chip (right), 160x120 each; every step-th video frame."""
    from PIL import Image
    images = []
    for c, a, z in zip(cells, b[:-1], b[1:]):
        chip = np.kron(scale2x(c), np.ones((160 // (2 * W),) * 2, np.uint8))
        for f in range(a, z):
            if f % step:
                continue
            pic = np.full((120, 328), 128, np.uint8)
            pic[:, :160] = np.kron(frames[f], np.ones((2, 2), np.uint8)) * 255
            pic[:, 168:] = chip * 255
            images.append(Image.fromarray(pic))
    images[0].save(path, save_all=True, append_images=images[1:],
                   duration=int(1000 * step / VIDEO_FPS), loop=0, optimize=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--frames", required=True, help="badapple80x60.bin (1-bit, 80x60, 30 fps)")
    ap.add_argument("--start", type=float, default=55.0, help="clip start in seconds (default 55)")
    ap.add_argument("--end", type=float, default=70.0, help="clip end in seconds (default 70)")
    ap.add_argument("--keyframes", type=int, default=128)
    ap.add_argument("--threshold", type=float, default=0.14,
                    help="no frame may differ from the source on more than this fraction of the screen (default 0.14)")
    ap.add_argument("--margin", type=float, default=1000.0,
                    help="least error gain (dot-frames) for a cell flip in step 2 (default 1000: off)")
    ap.add_argument("--trigger", type=float,
                    help="instead of steps 1-3: a new keyframe whenever the picture changes on more than this "
                         "fraction of the screen (pictures still fitted; --keyframes, --threshold not used)")
    ap.add_argument("--no-gif", action="store_true", help="skip docs/preview.gif")
    args = ap.parse_args()

    f0 = int(round(args.start * VIDEO_FPS))              # first source frame
    nF = int(round(args.end * VIDEO_FPS)) - f0           # video frames in the clip
    song_start = f0 * TICKS_PER_FRAME                    # original tick of the chip's reset state
    state = song_state(song_start)
    ev = load_positions()
    first = max(i for i, (p, n, t) in enumerate(ev) if t <= song_start)
    assert ev[first][:2] == (state["phrase"], state["note"]), (ev[first], state)
    frames = load_frames(args.frames)[f0:f0 + nF]
    P = dot_white(frames)
    if args.trigger is not None:
        b = trigger_cuts(P, args.trigger)
        cells = [refine(majority(P[a:e].sum(0), e - a), P[a:e], args.margin, np.inf)
                 for a, e in zip(b[:-1], b[1:])]
    else:
        b, cells = choose(P, args.keyframes, args.margin, args.threshold)
        assert errors(P, b, cells).max() <= args.threshold + 1e-9
    err = errors(P, b, cells)
    holds = [int(h) for h in np.diff(b)]
    end_tick = nF * TICKS_PER_FRAME                      # chip song ticks in the clip
    info = (f"{f0 / VIDEO_FPS:.2f} s to {(f0 + nF) / VIDEO_FPS:.2f} s of the video, "
            f"error against the source {100 * err.mean():.2f}% mean, {100 * err.max():.2f}% max")
    print(f"{len(cells)} keyframes, holds {min(holds)}..{max(holds)} frames: {info}")

    tables = full_song_tables()
    params, base, last_phrase, n_notes = write_song_rom(
        os.path.join(ROOT, "src", "song_rom.v"), tables, first, song_start + end_tick)
    params.update({k: v for k, v in state.items() if k.startswith("SONG_")})
    params["KF_BITS"], params["HOLD_BITS"] = write_video_rom(
        os.path.join(HERE, "video_rom_table.v"), cells, holds, info)
    check_params(params)
    print(f"song: phrases {base}..{base + last_phrase} ({params['PHRASE_BITS']}-bit counter), {n_notes} notes, "
          f"original ticks {song_start}..{song_start + end_tick}")

    json.dump({"keyframes": len(cells), "cells_w": W, "cells_h": H, "row_bits": ROW_BITS,
               "error_mean": float(err.mean()), "error_max": float(err.max()),
               "start_frame": f0, "song_start_tick": song_start,
               "keyframe_frames": [int(k) for k in b[:-1]], "holds": [int(h) for h in holds],
               "end_frame": int(nF), "end_tick": int(end_tick),
               "phrase_base": base, "last_phrase": last_phrase, "params": params,
               "keyframes_cells": ["".join(map(str, c.flatten())) for c in cells]},
              open(os.path.join(HERE, "clip.json"), "w"), indent=1)
    write_sheet(os.path.join(ROOT, "docs", "keyframes.png"), cells)
    if not args.no_gif:
        gif = os.path.join(ROOT, "docs", "preview.gif")
        render_gif(gif, frames, b, cells)   # 15 fps: datasheet images must be under 512 KB
        print(f"{gif}: {os.path.getsize(gif)} bytes")
    print("now run tools/optimize_rom.py to rebuild src/video_rom.v from tools/video_rom_table.v")


if __name__ == "__main__":
    main()
