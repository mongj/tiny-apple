/*
 * Copyright (c) 2026 mongj
 * SPDX-License-Identifier: Apache-2.0
 *
 * Tiny Apple: the start of the first verse of Bad Apple!!, song and video,
 * from one GF180 1x1 tile with no memory: both are stored as logic gates.
 *
 *   clk        25.175 MHz (VGA pixel clock)
 *   ui[0]      pause (1 = freeze song and video, VGA keeps running)
 *   uo[7:0]    Tiny VGA PMOD {HSYNC, B0, G0, R0, VSYNC, B1, G1, R1}
 *   uio[7]     1-bit audio (TT Audio PMOD), uio[6] inverted copy
 *
 * Video: keyframes of 20x15 cells, placed and drawn by tools/gen_clip.py to
 * be as close as it can get to the source frames, shown with Scale2x/EPX
 * corner rounding (40x30 effective, 16x16 px dots). Each keyframe is held
 * for a stored number of video frames (1/30 s = 2 VGA frames = 400 song
 * ticks), so music and picture share one time base. When the last keyframe
 * has been shown, song and video stop; reset plays the clip again.
 */

`default_nettype none

module tt_um_mongj_tiny_apple (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

  wire rst   = ~rst_n;
  wire pause = ui_in[0];

  // ---------------------------------------------------------------- song --
  // Song tick from the VGA line rate: 8 ticks every 21 lines,
  // 31,468.75 * 8 / 21 = 11,988 Hz (0.1% under the TT03 player's 12 kHz;
  // ticks land on line ends, at most one line = 32 us early or late).
  // Cheaper than a 12-bit divide-by-2098 counter.
  reg  [4:0] song_acc;
  wire [4:0] acc_sum = song_acc + 5'd8;
  wire       acc_hit = (acc_sum >= 5'd21);
  wire       line_end;
  wire       run;      // not paused and the clip has not ended
  wire       song_ce = run && line_end && acc_hit;

  always @(posedge clk) begin
    if (rst)                  song_acc <= 5'd0;
    else if (run && line_end) song_acc <= acc_hit ? acc_sum - 5'd21 : acc_sum;
  end

  // Where the clip sits in the song; tools/gen_clip.py prints these and
  // checks them. Reset loads the original player's state at the clip's
  // first tick: note SONG_NOTE0 of the phrase its counter calls 0, and the
  // player's cycle, length LFSR, tone counter and speaker.
  localparam PHRASE_BITS   = 4;
  localparam SONG_NOTE0    = 5;
  localparam HIGHKEY_FROM  = 81;
  localparam SONG_CYCLE0   = 0;
  localparam SONG_TICKS0   = 1555;
  localparam SONG_COUNTER0 = 37;
  localparam SONG_SPEAKER0 = 1;

  wire                   speaker;
  wire [PHRASE_BITS-1:0] phrase;
  wire [2:0]             note;

  bad_apple_song #(
      .PHRASE_BITS (PHRASE_BITS),
      .NOTE0       (SONG_NOTE0),
      .HIGHKEY_FROM(HIGHKEY_FROM),
      .CYCLE0      (SONG_CYCLE0),
      .TICKS0      (SONG_TICKS0),
      .COUNTER0    (SONG_COUNTER0),
      .SPEAKER0    (SONG_SPEAKER0)
  ) song_i (
      .clk    (clk),
      .rst    (rst),
      .ce     (song_ce),
      .speaker(speaker),
      .phrase (phrase),
      .note   (note)
  );

  // ----------------------------------------------------------- VGA timing --
  // 640x480 @ 60 Hz: 800 x 525 pixel clocks. The picture is 20x15 cells of
  // 32x32 px, so cell and dot addresses are bits of the counters.
  reg [9:0] hx;  // 0..799
  reg [9:0] vy;  // 0..524

  assign line_end = (hx == 10'd799);
  wire frame_end  = (vy == 10'd524);

  // Asynchronous reset: with a synchronous one, synthesis folded the reset of
  // a counter bit into logic that also reads it, so gate-level simulation
  // never left X (real silicon would). The reset pin of dffrnq avoids that.
  always @(posedge clk or posedge rst) begin
    if (rst) begin
      hx <= 10'd0;
      vy <= 10'd0;
    end else begin
      hx <= line_end ? 10'd0 : hx + 10'd1;
      if (line_end) vy <= frame_end ? 10'd0 : vy + 10'd1;
    end
  end

  wire hsync   = !((hx >= 10'd656) && (hx < 10'd752));
  wire vsync   = !((vy == 10'd490) || (vy == 10'd491));
  wire visible = (hx < 10'd640) && (vy < 10'd480);

  // ------------------------------------------------------------ keyframe --
  // A video frame is two VGA frames. vid_tick marks the end of each one, at
  // the start of vertical blanking (end of line 479), so a new keyframe is in
  // place before the next frame's first row is latched. Keyframe kf is shown
  // for hold(kf) + 1 video frames; after the last one the clip is done.
  localparam KF_BITS   = 6;  // tools/gen_clip.py checks both
  localparam HOLD_BITS = 5;

  reg                  vid_half;  // second VGA frame of the video frame
  reg  [KF_BITS-1:0]   kf;
  reg  [HOLD_BITS-1:0] shown;     // video frames of this keyframe already shown
  reg                  done;
  wire [HOLD_BITS-1:0] kf_hold;
  wire                 kf_last;

  assign run = !pause && !done;
  wire vblank_start = line_end && (vy == 10'd479);
  wire vid_tick     = run && vblank_start && vid_half;

  video_hold hold_i (.k(kf), .hold(kf_hold), .last(kf_last));

  always @(posedge clk) begin
    if (rst) begin
      vid_half <= 1'b0;
      kf       <= {KF_BITS{1'b0}};
      shown    <= {HOLD_BITS{1'b0}};
      done     <= 1'b0;
    end else begin
      if (run && vblank_start) vid_half <= !vid_half;
      if (vid_tick) begin
        if (shown != kf_hold) shown <= shown + 1'b1;
        else if (kf_last)     done  <= 1'b1;
        else begin
          kf    <= kf + 1'b1;
          shown <= {HOLD_BITS{1'b0}};
        end
      end
    end
  end

  // ------------------------------------------------------------ picture --
  // Cell (lx, row) is 32x32 px; each is split into 2x2 dots of 16 px for EPX.
  // EPX needs the cell row above or below as well as the current one. One
  // 20-bit register holds the previous cell row, and the ROM is addressed
  // half a cell ahead, so the pair (register, ROM) is always (r, r+1):
  //   top half of row r+1    : current = ROM (r+1), vertical neighbour = reg (r)
  //   bottom half of row r   : current = reg (r),   vertical neighbour = ROM (r+1)
  // The ROM address only changes at the end of a line.
  wire [3:0] rom_row = (vy >= 10'd480)  ? 4'd0 :
                       (vy >= 10'd464)  ? 4'd14 : vy[8:5] + {3'd0, vy[4]};
  wire [19:0] rom_bits;

  video_rom rom_i (
      .k   (kf),
      .row (rom_row),
      .bits(rom_bits)
  );

  reg [19:0] prev_row;
  always @(posedge clk) begin
    // latch row r at the end of the top half of row r (and row 0 in vblank
    // and reset, when the ROM is addressed at row 0)
    if (rst || (line_end && ((vy[4:0] == 5'd15) || frame_end))) prev_row <= rom_bits;
  end

  // EPX on the four cells around this dot: the centre c, its horizontal
  // neighbour, its vertical neighbour and the diagonal. If the three
  // neighbours agree the dot takes their value, else the centre's.
  wire        y_half  = vy[4];
  wire        x_half  = hx[4];
  wire [4:0]  lx      = hx[9:5];  // 0..19 while visible
  // rows shifted by one cell towards this dot's side (edge replicated)
  wire [19:0] prev_sh = x_half ? {prev_row[19], prev_row[19:1]} : {prev_row[18:0], prev_row[0]};
  wire [19:0] rom_sh  = x_half ? {rom_bits[19], rom_bits[19:1]} : {rom_bits[18:0], rom_bits[0]};
  wire p_c = prev_row[lx];  // previous row, this column
  wire p_n = prev_sh[lx];   // previous row, neighbour column
  wire r_c = rom_bits[lx];  // ROM row, this column
  wire r_n = rom_sh[lx];    // ROM row, neighbour column
  // y_half: centre is p_c (neighbours p_n, r_c, r_n); else centre is r_c
  wire c_px  = y_half ? p_c : r_c;
  wire agree = (p_n == r_n) && (y_half ? (r_c == r_n) : (p_c == p_n));
  wire dot   = agree ? r_n : c_px;

  // ------------------------------------------------------------- outputs --
  reg px_o, hs_o, vs_o;
  always @(posedge clk) begin
    px_o <= visible && dot;
    hs_o <= hsync;
    vs_o <= vsync;
  end

  assign uo_out  = {hs_o, px_o, px_o, px_o, vs_o, px_o, px_o, px_o};
  // silent once the clip is done (the song's speaker register holds its last level)
  wire audio = speaker && !done;
  assign uio_out = {audio, ~audio, 6'b0};
  assign uio_oe  = 8'b1100_0000;

  wire _unused = &{ena, ui_in[7:1], uio_in, phrase, note, 1'b0};

endmodule

`default_nettype wire
