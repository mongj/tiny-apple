/*
 * Copyright (c) 2026 mongj
 * SPDX-License-Identifier: Apache-2.0
 *
 * Tiny Apple: the whole Bad Apple!! song and video from one GF180 1x1 tile,
 * with no memory: both are stored as logic gates.
 *
 *   clk        25.175 MHz (VGA pixel clock)
 *   ui[0]      pause (1 = freeze song and video, VGA keeps running)
 *   uo[7:0]    Tiny VGA PMOD {HSYNC, B0, G0, R0, VSYNC, B1, G1, R1}
 *   uio[7]     1-bit audio (TT Audio PMOD), uio[6] inverted copy
 *
 * Video: keyframes of 16x12 cells chosen at scene cuts by tools/gen_video_rom.py,
 * shown with Scale2x/EPX corner rounding (32x24 effective, 20x20 px dots).
 * The keyframe follows the song position (phrase, note), so music and
 * picture cannot drift and the video needs no frame counter.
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
  // 25,175,000 / 2098 = 11,999.5 Hz song tick (same as the TT03 player).
  reg  [11:0] song_div;
  wire        song_ce = !pause && (song_div == 12'd2097);

  always @(posedge clk) begin
    if (rst)          song_div <= 12'd0;
    else if (song_ce) song_div <= 12'd0;
    else if (!pause)  song_div <= song_div + 12'd1;
  end

  wire       speaker;
  wire [7:0] phrase;
  wire [2:0] note;

  bad_apple_song song_i (
      .clk    (clk),
      .rst    (rst),
      .ce     (song_ce),
      .speaker(speaker),
      .phrase (phrase),
      .note   (note)
  );

  // ----------------------------------------------------------- VGA timing --
  // 640x480 @ 60 Hz counted in 20-pixel cells so the picture address needs
  // no divider: hx = xc*20 + xs (40 cells = 800), vy = yc*20 + ys (525 lines:
  // 26 full cells and a last cell of 5 lines).
  reg [4:0] xs;  // 0..19
  reg [5:0] xc;  // 0..39
  reg [4:0] ys;  // 0..19
  reg [4:0] yc;  // 0..26

  wire x_wrap    = (xs == 5'd19);
  wire line_end  = x_wrap && (xc == 6'd39);
  wire y_wrap    = (ys == 5'd19);
  wire frame_end = (yc == 5'd26) && (ys == 5'd4);

  always @(posedge clk) begin
    if (rst) begin
      xs <= 5'd0;
      xc <= 6'd0;
      ys <= 5'd0;
      yc <= 5'd0;
    end else begin
      xs <= x_wrap ? 5'd0 : xs + 5'd1;
      if (x_wrap) xc <= line_end ? 6'd0 : xc + 6'd1;
      if (line_end) begin
        ys <= (y_wrap || frame_end) ? 5'd0 : ys + 5'd1;
        if (frame_end)   yc <= 5'd0;
        else if (y_wrap) yc <= yc + 5'd1;
      end
    end
  end

  // hsync low for hx in [656, 752): cells 32.16 .. 37.12
  wire hsync = !(((xc == 6'd32) && (xs >= 5'd16)) ||
                 ((xc >= 6'd33) && (xc <= 6'd36)) ||
                 ((xc == 6'd37) && (xs < 5'd12)));
  // vsync low for vy in [490, 492): cell 24, lines 10 and 11
  wire vsync   = !((yc == 5'd24) && (ys[4:1] == 4'd5));
  wire visible = !xc[5] && (yc < 5'd24);

  // ------------------------------------------------------------ keyframe --
  // Keyframe counter: steps when the song reaches the position where the
  // next keyframe starts, and restarts with the song (phrase 1, note 7 is the
  // first position after reset and after every loop).
  reg  [5:0]  kf;
  wire [10:0] kf_next_pos;

  video_next next_i (.k(kf), .pos(kf_next_pos));

  always @(posedge clk) begin
    if (rst || ({phrase, note} == {8'd1, 3'd7})) kf <= 6'd0;
    else if ({phrase, note} == kf_next_pos)     kf <= kf + 6'd1;
  end

  // ------------------------------------------------------------ picture --
  // Coarse cell (lx, row) is 40x40 px; each is split into 2x2 dots for EPX.
  // EPX needs the cell row above or below as well as the current one. One
  // 16-bit register holds the previous coarse row, and the ROM is addressed
  // half a cell ahead, so the pair (register, ROM) is always (r, r+1):
  //   top half of row r+1    : current = ROM (r+1), vertical neighbour = reg (r)
  //   bottom half of row r   : current = reg (r),   vertical neighbour = ROM (r+1)
  // The ROM address only changes at the end of a line.
  wire [3:0] rom_row = (yc >= 5'd24) ? 4'd0 :
                       (yc == 5'd23) ? 4'd11 : yc[4:1] + {3'd0, yc[0]};
  wire [15:0] rom_bits;

  video_rom rom_i (
      .k   (kf),
      .row (rom_row),
      .bits(rom_bits)
  );

  reg [15:0] prev_row;
  always @(posedge clk) begin
    // latch row r at the end of the top half of row r (and row 0 during vblank
    // and reset, when the ROM is addressed at row 0)
    if (rst || (line_end && ((y_wrap && !yc[0]) || frame_end))) prev_row <= rom_bits;
  end

  wire        y_half  = yc[0];
  wire [15:0] cur_row = y_half ? prev_row : rom_bits;
  wire [15:0] nb_row  = y_half ? rom_bits : prev_row;
  wire [3:0]  lx      = xc[4:1];
  wire        x_half  = xc[0];
  wire [3:0]  nx      = x_half ? ((lx == 4'd15) ? lx : lx + 4'd1)
                               : ((lx == 4'd0)  ? lx : lx - 4'd1);

  wire c_px = cur_row[lx];
  wire h_nb = cur_row[nx];
  wire v_nb = nb_row[lx];
  wire d_nb = nb_row[nx];
  wire dot  = ((h_nb == v_nb) && (h_nb == d_nb)) ? h_nb : c_px;

  // ------------------------------------------------------------- outputs --
  reg px_o, hs_o, vs_o;
  always @(posedge clk) begin
    px_o <= visible && dot;
    hs_o <= hsync;
    vs_o <= vsync;
  end

  assign uo_out  = {hs_o, px_o, px_o, px_o, vs_o, px_o, px_o, px_o};
  assign uio_out = {speaker, ~speaker, 6'b0};
  assign uio_oe  = 8'b1100_0000;

  wire _unused = &{ena, ui_in[7:1], uio_in, 1'b0};

endmodule

`default_nettype wire
