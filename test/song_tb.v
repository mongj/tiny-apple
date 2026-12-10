`default_nettype none
`timescale 1ns / 1ps

// Song checks, one clock per 12 kHz tick (ce = 1):
//  1. src/song.v plays the same bitstream as the verbatim TT03 player
//     (test/tt03_player_ref.v) on every tick up to the loop point.
//  2. After the loop it replays the start of the song exactly.
//  3. With +notes=<file> it writes the tick at which each (phrase, note)
//     starts; tools/gen_video_rom.py reads this as tools/song_notes.csv.
// Run: iverilog -g2005 -o song.vvp test/song_tb.v test/tt03_player_ref.v src/song.v src/song_rom.v && vvp song.vvp
module song_tb;
  reg clk = 1'b0;
  reg rst = 1'b1;
  always #5 clk = ~clk;

  wire [7:0] ref_out;
  tt03_ref_player ref_i (.io_in({6'b0, rst, clk}), .io_out(ref_out));

  wire       speaker;
  wire [7:0] phrase;
  wire [2:0] note;
  bad_apple_song dut (.clk(clk), .rst(rst), .ce(1'b1), .speaker(speaker), .phrase(phrase), .note(note));

  localparam integer HEAD = 200000;
  reg head [0:HEAD-1];

  integer t = 0, mism = 0, loop_t = -1, loop_mism = 0, toggles = 0, fd = 0;
  reg [10:0] last_pos = 11'h7ff;
  reg prev = 1'b0;
  reg [8*256-1:0] notes_file;

  initial begin
    if ($value$plusargs("notes=%s", notes_file)) begin
      fd = $fopen(notes_file, "w");
      $fdisplay(fd, "# phrase,note,tick  (song tick at which each song position starts; written by test/song_tb.v)");
    end
    repeat (3) @(posedge clk);
    #1 rst = 1'b0;
  end

  always @(posedge clk) if (!rst) begin
    if ({phrase, note} != last_pos) begin
      if (fd != 0 && loop_t < 0 && !(t > 10 && phrase == 8'd1 && note == 3'd7)) $fdisplay(fd, "%0d,%0d,%0d", phrase, note, t);
      last_pos <= {phrase, note};
    end
    if (loop_t < 0) begin
      if (t < HEAD) head[t] = speaker;
      if (speaker !== ref_out[0]) mism = mism + 1;
      if (speaker != prev) toggles = toggles + 1;
      prev = speaker;
      if (t > 10 && phrase == 8'd1 && note == 3'd7 && last_pos[10:3] == 8'd154) loop_t = t;
    end else begin
      // phrase 1 started at tick 1 after reset; the loop restarts it at loop_t
      if (t - loop_t + 1 < HEAD && speaker !== head[t - loop_t + 1]) loop_mism = loop_mism + 1;
      if (t - loop_t + 1 >= HEAD) begin
        $display("song: %0d ticks to loop, %0d toggles, %0d mismatches vs TT03, %0d mismatches after loop",
                 loop_t, toggles, mism, loop_mism);
        if (fd != 0) $fclose(fd);
        if (mism == 0 && loop_mism == 0 && toggles > 10000) $display("PASS");
        else $display("FAIL");
        $finish;
      end
    end
    t = t + 1;
  end
endmodule
