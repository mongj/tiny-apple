![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Tiny Apple

The start of the first verse of *Bad Apple!!* (0:55.0 to 1:10.0), song and shadow-art video, on a VGA monitor from a 1x2 Tiny Tapeout tile on GF180. There is no memory: the melody and all 128 pictures are logic gates.

![Source (left) and chip output (right)](docs/preview.gif)

- Video: 128 keyframes of 20x15 cells, smoothed with Scale2x to 40x30 and shown at 640x480 / 60 Hz on a Tiny VGA PMOD. When each appears and what it shows are optimised against the source frames: on average 6.2% of the screen differs from the source, and never more than 12.4%.
- Song: the TT03 Bad Apple player, bit-exact over the clip, on `uio[7]` (inverted copy on `uio[6]`). Song and video share one time base and stop together after 15 s.
- Clock 25.175 MHz. `ui[0]` pauses both; reset plays the clip again.

See [docs/info.md](docs/info.md) for how it works and how to test it.

## Layout

| Path | What |
|---|---|
| `src/project.v` | Top level: VGA timing, keyframe sequencer, Scale2x, song tick |
| `src/song.v`, `src/song_rom.v` | Song player and the part of its tables the clip plays (generated) |
| `src/video_rom.v` | Keyframe pictures (as an optimised gate netlist) and how long each is held (generated) |
| `tools/gen_clip.py` | Places the keyframes and draws them to fit the source; writes `src/song_rom.v`, the readable keyframe tables `tools/video_rom_table.v`, `tools/clip.json` and the docs images |
| `tools/optimize_rom.py` | Turns `tools/video_rom_table.v` into `src/video_rom.v` with ABC's `&deepsyn`, and checks the two agree |
| `test/` | cocotb tests, song bit-exactness test, keyframe schedule test |
