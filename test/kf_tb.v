`default_nettype none
`timescale 1ns / 1ps

// Keyframe schedule check: runs the whole song (and its loop) with the song
// tick forced to every other clock, and writes the keyframe shown at every
// song position. test/check_kf.py compares that with tools/video_keyframes.json.
// Run: iverilog -g2005 -o kf.vvp test/kf_tb.v src/project.v src/song.v src/song_rom.v src/video_rom.v
//      vvp kf.vvp +out=kf.csv && python3 test/check_kf.py kf.csv
module kf_tb;
  reg clk = 1'b0;
  reg rst_n = 1'b0;
  always #5 clk = ~clk;

  wire [7:0] uo_out, uio_out, uio_oe;
  tt_um_mongj_tiny_apple dut (
      .ui_in(8'b0), .uo_out(uo_out), .uio_in(8'b0), .uio_out(uio_out), .uio_oe(uio_oe),
      .ena(1'b1), .clk(clk), .rst_n(rst_n));

  reg half = 1'b0;
  always @(posedge clk) half <= ~half;
  initial force dut.song_ce = half;

  integer fd, loops = 0;
  reg [10:0] last = 11'h7ff;
  reg [8*256-1:0] out;
  initial begin
    if (!$value$plusargs("out=%s", out)) out = "kf.csv";
    fd = $fopen(out, "w");
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
  end

  // log one line per song position, a few clocks after it starts
  reg [3:0] settle = 0;
  always @(posedge clk) if (rst_n) begin
    if ({dut.phrase, dut.note} != last) begin
      last <= {dut.phrase, dut.note};
      settle <= 4'd3;
      if ({dut.phrase, dut.note} == {8'd1, 3'd7} && last[10:3] == 8'd154) begin
        loops = loops + 1;
        if (loops == 2) begin $fclose(fd); $finish; end
      end
    end else if (settle != 0) begin
      settle <= settle - 1;
      if (settle == 1) $fdisplay(fd, "%0d,%0d,%0d,%0d", loops, dut.phrase, dut.note, dut.kf);
    end
  end
endmodule
