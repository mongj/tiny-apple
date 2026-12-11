## How it works

Tiny Apple plays the start of the first verse of *Bad Apple!!* (0:55.0 to 1:10.0, 15 seconds), song and shadow-art video together, on a VGA monitor from a single GF180 1x1 tile. There is no memory on or off the chip: the melody and all 64 pictures are stored as logic gates.

![Source (left) and chip output (right), in real time](preview.gif)

### Video

* **Fitted to the source.** The clip has 450 video frames and room for 64 pictures. `tools/gen_clip.py` chooses where each picture starts and what it shows so that the screen differs as little as possible from the 80x60 source frames, counted over every frame of the clip. The cuts come from dynamic programming over all ways to split the clip into 64 runs in which no frame differs from its picture on more than 14% of the screen (the threshold), so the worst frame is capped as well as the average minimised. Each picture's cells are then flipped wherever that lowers the error through Scale2x by a margin, and the boundaries are moved where neighbouring pictures fit better. On average 6.8% of the screen differs from the source frame, and never more than 13.3%.

  | On this clip, against the source frames | Keyframes | Mean error | Worst frame |
  |---|---|---|---|
  | 16x12 cells, new keyframe at 15% change (the earlier method) | 38 | 11.6% | 20.9% |
  | 20x15 cells, new keyframe at 15% change, pictures fitted (`--trigger 0.15`) | 46 | 8.4% | 15.3% |
  | 20x15 cells, new keyframe at 12% change, pictures fitted (`--trigger 0.12`) | 64 | 7.4% | 14.4% |
  | 20x15 cells, new keyframe at 10% change, pictures fitted (`--trigger 0.10`, does not fit) | 86 | 6.9% | 12.6% |
  | 20x15 cells, keyframes placed for least error, every frame within 14%, pictures fitted (this chip) | 64 | 6.82% | 13.3% |
* **Held for a stored number of frames.** Each keyframe is shown for a stored number of video frames (1/30 s each; 1 to 29). A video frame is two VGA frames, which is exactly 400 song ticks, so picture and music share one time base and cannot drift.
* **Scale2x.** Each keyframe is 20x15 cells. Each cell is drawn as 2x2 dots of 16x16 pixels with EPX corner rounding, giving a 40x30 picture with rounded silhouettes. EPX needs the cell row above or below. One 20-bit register holds the previous cell row, and the ROM is addressed half a cell ahead, so the register and the ROM always hold rows r and r+1.
* **VGA timing.** 640x480 at 60 Hz from plain 10-bit pixel and line counters. Cells are 32 pixels, so the cell column, row and dot within the cell are bits of the counters. Keyframes change at the start of vertical blanking.

![All 64 keyframes as the chip draws them](keyframes.png)

### Song

The melody is shadow1229's TT03 Bad Apple player in the lean form written by cider (pcider/tt-bad-apple-art), played as a 1-bit square wave on `uio[7]` with an inverted copy on `uio[6]` for a piezo. Only the part that plays with the clip is on the chip: from note 5 of phrase 48 to phrase 57, 23 distinct notes. The clip starts at exactly 55.000 s, in the middle of a note. Reset loads the original player's whole state at that moment: the song position (note 5 of phrase 48), the length LFSR, the tone counter, the cycle counter and the speaker. So from the first tick the chip plays exactly what the original plays from there, and song tick 660,000 is video frame 1650, in step. Over the clip the speaker bitstream is identical, tick for tick, to the original TT03 player (`test/song_tb.v` checks all 180,000 ticks, the first included).

The song tick is taken from the VGA line rate: 8 ticks every 21 lines, 11,988 Hz, 0.1% under TT03's 12 kHz.

When the last keyframe has been shown, song and video stop: the speaker goes quiet and the last picture stays on screen. Reset plays the clip again.

### Area

| Block | Cell area (synthesis, um2) |
|---|---|
| Keyframe pictures (64 x 20x15 cells) | ~14,200 |
| Everything else: VGA timing, keyframe sequencer and hold times, Scale2x, song engine and tables | ~17,200 |

The tile is 346.64 x 160.72 um. What decides how good the picture can be is the area of the picture table, so the clip is tuned for error per gate:

* **20x15 cells.** At the same gate count, 20x15 cells give less error than 16x12 with more keyframes, and far less than 32x24 without Scale2x.
* **A margin for cell flips.** Pictures fitted cell by cell to the source are noisier and take more gates. Flipping a cell only when it gains at least 12 dot-frames saves enough gates for more keyframes: at the same gate count, 64 keyframes with this margin beat 52 to 72 keyframes with other margins (1-48).
* **Don't-care table entries.** Rows 15 and up and keyframes past the last are never read, so the generated tables leave them undefined and synthesis can share more logic.
* **Pre-optimised picture table.** `tools/optimize_rom.py` gives ABC's `&deepsyn` 15 minutes on the picture table and writes the result as an AND/inverter netlist (`src/video_rom.v`), about a quarter smaller than the plain case statement. The script checks the netlist against the readable tables (`tools/video_rom_table.v`) on every address the chip reads.
* **Module-by-module synthesis** (`SYNTH_HIERARCHY_MODE` = `deferred_flatten`), which keeps the tables from being merged into the top level before they are optimised.
* **Layout settings.** The design-rule repair limits are raised from 3 ns / fanout 10 to 8 ns / 30 (the GF180 cells are characterised up to 8.6 ns); at the defaults, repair grew the cell area by half. Placement target density is 82%. At this fill, which density routes cleanly is close to luck: for this design 80% and 84% left hundreds of routing violations.

The final layout uses 71% of the core and passes routing, DRC, LVS and antenna checks. Global routing puts Metal3, the only horizontal routing layer, at 102% of its derated capacity, and the detailed router clears it.

Setup slack at 25.175 MHz is +8.1 ns at the typical corner (25 C, 3.3 V). The slow corner (125 C, 3.0 V) misses by 27 ns.

## How to test

1. Plug a Tiny VGA PMOD into the output header and connect a VGA monitor.
2. Plug a TT Audio PMOD into the bidirectional header, or connect a piezo between `uio[7]` and `uio[6]`.
3. Set the clock to 25.175 MHz, set `ui[0]` = 0, and reset.
4. Song and video start together and stop after 15 s. Set `ui[0]` = 1 to pause both (the monitor stays synced). Pulse `rst_n` to play again.

Simulation, from the repository root:

```sh
make -C test                       # cocotb: VGA timing, pictures dot by dot, audio and pause, end of clip
iverilog -g2005 -DPHRASE_BITS=4 -DNOTE0=5 -DHIGHKEY_FROM=81 -DCYCLE0=0 -DTICKS0=1555 -DCOUNTER0=37 -DSPEAKER0=1 -o song.vvp \
  test/song_tb.v test/tt03_player_ref.v src/song.v src/song_rom.v \
  && vvp song.vvp +skip=660000 +end=180000   # song against TT03, every tick of the clip
iverilog -g2005 -o clip.vvp test/clip_tb.v src/project.v src/song.v src/song_rom.v src/video_rom.v \
  && vvp clip.vvp +out=clip.csv && python3 test/check_clip.py clip.csv   # keyframe schedule
```

Rebuilding the clip needs `badapple80x60.bin` from shadow1229/tt07-vga-player (not included), iverilog and yosys:

```sh
python3 tools/gen_clip.py --frames badapple80x60.bin --start 55 --end 70 --keyframes 64 --margin 12 --threshold 0.14
python3 tools/optimize_rom.py --time 900 --seed 2   # tools/video_rom_table.v -> src/video_rom.v (15 min)
```

`gen_clip.py` cuts the clip at `--start` and `--end` (to the nearest video frame), and writes `tools/video_rom_table.v`, `src/song_rom.v` (cut from the full tables in `tools/song_rom_full.v`), `tools/clip.json` and the two images above. It checks that the song position and counter widths in `src/project.v` (`PHRASE_BITS`, `SONG_NOTE0`, `HIGHKEY_FROM`, the `SONG_*0` reset values, `KF_BITS`, `HOLD_BITS`) match the tables, and prints the values to set if not.

## External hardware

* [Tiny VGA PMOD](https://github.com/mole99/tiny-vga) on `uo[7:0]`
* [TT Audio PMOD](https://github.com/MichaelBell/tt-audio-pmod) on `uio[7]`, or a piezo between `uio[7]` and `uio[6]`

## Credits

* Song player: shadow1229/tt03-bad-apple (Apache-2.0), in the lean rewrite from pcider/tt-bad-apple-art (Apache-2.0); the song tables and `test/tt03_player_ref.v` come from that project.
* Source frames: shadow1229/tt07-vga-player (Apache-2.0).
* *Bad Apple!!* shadow-art PV by Anira; song by Alstroemeria Records feat. nomico, from the original by ZUN / Team Shanghai Alice.
