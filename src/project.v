/*
 * Copyright (c) 2024 Ciro Cattuto
 * based on the VGA examples by Uri Shaked
 * and on tt07-conway-term (https://github.com/ccattuto/tt07-conway-term)
 * SPDX-License-Identifier: Apache-2.0
 *
 * Area-optimised rewrite to fit a single GF180 tile:
 *   - 16x8 toroidal board held in ONE shift ring that rotates every clock
 *     (no per-cell write-enable muxes, no second "next state" array)
 *   - the next generation is computed in a single N-clock pass; a short
 *     delay line of recently emitted (old) cells provides the 3x3 window
 *   - one N:1 mux reads the ring for display
 */

`default_nettype none

module tt_um_vga_example(
  input  wire [7:0] ui_in,    // Dedicated inputs
  output wire [7:0] uo_out,   // Dedicated outputs
  input  wire [7:0] uio_in,   // IOs: Input path
  output wire [7:0] uio_out,  // IOs: Output path
  output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
  input  wire       ena,      // always 1 when the design is powered, so you can ignore it
  input  wire       clk,      // clock
  input  wire       rst_n     // reset_n - low to reset
);

// ----------------- PARAMETERS -------------------------

// Board is COLS x ROWS, stored column-major: cell index = col * ROWS + row,
// so the storage stride is S = ROWS.
localparam logCOLS = 4, logROWS = 3;          // 16 x 8 board
localparam logN    = logCOLS + logROWS;
localparam N       = 1 << logN;
localparam S       = 1 << logROWS;
localparam F       = 2*S - 1;                 // max forward neighbour offset
localparam WLEN    = 2*F + 1;                 // window covers offsets -F..+F

localparam FRAMES_PER_GEN = 6;                // 60 Hz / 6 = 10 generations per second
localparam GEN_LINE       = 490;              // vblank line on which a generation pass runs

// ----------------- IO -------------------------

wire running   = ~ui_in[0];   // ui[0]: pause
wire randomize =  ui_in[1];   // ui[1]: re-seed the board on the next generation
wire fast      =  ui_in[2];   // ui[2]: one generation per frame

wire hsync, vsync, video_active;
wire [9:0] pix_x, pix_y;
wire [1:0] R, G, Bl;

// TinyVGA PMOD
assign uo_out  = {hsync, Bl[0], G[0], R[0], vsync, Bl[1], G[1], R[1]};
assign uio_out = 0;
assign uio_oe  = 0;
wire _unused_ok = &{ena, ui_in[7:3], uio_in};

wire reset = ~rst_n;

hvsync_generator hvsync_gen(
  .clk(clk),
  .reset(reset),
  .hsync(hsync),
  .vsync(vsync),
  .display_on(video_active),
  .hpos(pix_x),
  .vpos(pix_y)
);

// ----------------- BOARD STORAGE -------------------------
//
// ring[k] holds "slot" (k + t) mod N at time t; the ring rotates every clock.
// Cell c lives in slot (c + off) mod N. We track e = (t - off) mod N, so
// cell c is currently in ring[(c - e) mod N].

reg [N-1:0]    ring;
reg [WLEN-1:0] win;           // win[j] = value emitted from ring[0] j+1 clocks ago
reg [logN-1:0] e;

wire head = ring[0];
wire ring_in;

always @(posedge clk) begin
  ring <= {ring_in, ring[N-1:1]};
  win  <= {win[WLEN-2:0], head};
end

// ----------------- GENERATION CONTROL -------------------------

reg [2:0] frame_cnt;
reg       seed;               // pending randomisation (set by reset)
reg       pass_go;            // a pass runs on the next GEN_LINE
reg       pass_rnd;           // that pass writes random cells

// The pass decision is latched one line ahead so it is stable for the whole pass.
wire arm_line  = (pix_y == GEN_LINE - 1) & (pix_x == 0);
wire gen_due   = fast | (frame_cnt == 0);
wire do_pass   = (pix_y == GEN_LINE) & pass_go;
wire in_pass   = do_pass & (pix_x < N);
wire pass_last = do_pass & (pix_x == N - 1);

always @(posedge clk) begin
  if (reset) begin
    frame_cnt <= 0;
    seed      <= 1;
    pass_go   <= 0;
    pass_rnd  <= 0;
    e         <= 0;
  end else begin
    if (arm_line) begin
      pass_go  <= seed | (running & gen_due);
      pass_rnd <= seed | randomize;
      if (running)
        frame_cnt <= (frame_cnt == FRAMES_PER_GEN - 1) ? 3'd0 : frame_cnt + 3'd1;
    end
    if (pass_last)
      seed <= 0;
    // ring slot t gets the new value of the cell emitted F+1 clocks earlier,
    // so each pass moves the board forward by F+1 = 2S slots.
    e <= pass_last ? e + 1'b1 - 2*S : e + 1'b1;
  end
end

// ----------------- RNG -------------------------

reg [15:0] lfsr;
wire rng = lfsr[0];

always @(posedge clk) begin
  if (reset)
    lfsr <= 16'h0001;
  else
    lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
end

// ----------------- NEXT STATE (Conway rules) -------------------------
//
// During a pass the centre cell is win[F] = cell (e - 2S), so its row is
// e mod S. Cell (centre + o) is win[F - o]. Rows wrap inside each column;
// columns wrap through the ring.

wire [logROWS-1:0] crow = e[logROWS-1:0];
wire top = (crow == 0);
wire bot = (crow == S - 1);

wire n_l  = win[F + S];
wire n_r  = win[F - S];
wire n_u  = top ? win[F - (S - 1)]     : win[F + 1];
wire n_d  = bot ? win[F + (S - 1)]     : win[F - 1];
wire n_lu = top ? win[F + S - (S - 1)] : win[F + S + 1];
wire n_ld = bot ? win[F + S + (S - 1)] : win[F + S - 1];
wire n_ru = top ? win[F - S - (S - 1)] : win[F - S + 1];
wire n_rd = bot ? win[F - S + (S - 1)] : win[F - S - 1];

wire [3:0] neighbours = {3'b0, n_l} + n_r + n_u + n_d + n_lu + n_ld + n_ru + n_rd;
wire alive     = win[F];
wire next_cell = (neighbours == 3) | (alive & (neighbours == 2));

assign ring_in = in_pass ? (pass_rnd ? rng : next_cell) : head;

// ----------------- DISPLAY -------------------------
//
// 32x32 pixel cells, board area x = 64..575, y = 128..383

wire frame_active = (pix_x >= 64) && (pix_x < 576) && (pix_y >= 128) && (pix_y < 384);

wire [logCOLS-1:0] col  = pix_x[8:5] - 4'd2;
wire [logROWS-1:0] row  = {~pix_y[7], pix_y[6:5]};
wire [logN-1:0]    pidx = {col, row} - e;
wire cell_alive = ring[pidx];

// round "live cell" icon: 8x8 bitmap scaled x4
wire [2:0] ix = pix_x[4:2];
wire [2:0] iy = pix_y[4:2];
wire ix_in  = (ix != 0) && (ix != 7);
wire iy_in  = (iy != 0) && (iy != 7);
wire corner = (ix == 1 || ix == 6) && (iy == 1 || iy == 6);
wire icon_pixel = ix_in & iy_in & ~corner;

wire lit = video_active & frame_active;
wire on  = cell_alive & icon_pixel;

assign R  = lit ? {on, 1'b1} : 2'b00;
assign G  = lit ? {on, 1'b1} : 2'b00;
assign Bl = 2'b01;

endmodule
