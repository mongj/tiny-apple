/*
 * Copyright (c) 2023 shadow1229, 2026 cider, 2026 mongj
 * SPDX-License-Identifier: Apache-2.0
 *
 * Bad Apple!! melody: the lean 33-flip-flop rewrite by cider
 * (pcider/tt-bad-apple-art, src/player.v) of shadow1229's TT03 player.
 * Tables are in song_rom.v (unchanged from that project).
 *
 * Changes for this project:
 *   - plain clk/rst/ce ports;
 *   - the song loops after phrase LAST_PHRASE instead of running through
 *     the ~3 minutes of filler phrases that follow the 219 s song; on a loop
 *     it restarts at phrase 1, note 7, which is where reset leads after its
 *     2-tick phrase 0;
 *   - phrase and note are exported as the video time base, so the video
 *     needs no frame counter of its own.
 * Up to the loop point the speaker bitstream is identical to the original
 * (checked by test/song_tb.v).
 */

`default_nettype none

module bad_apple_song #(
    parameter [7:0] LAST_PHRASE = 8'd154
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       ce,        // 12 kHz song tick
    output reg        speaker,
    output reg  [7:0] phrase,    // song position, 1..LAST_PHRASE (0 only right after reset)
    output reg  [2:0] note       // note of the phrase, counts down from 7
);

  reg [1:0]  cycle;
  reg [10:0] ticks;
  reg [7:0]  counter;

  wire [4:0]  phrase_code;
  wire [6:0]  tone;
  wire [7:0]  freq;
  wire [10:0] seed;

  wire is_highkey = (phrase >= 8'd129);
  wire last_note  = tone[6];

  song_phrase_rom phrase_rom_i (.a(phrase), .d(phrase_code));
  song_note_rom   note_rom_i   (.a({phrase_code, note}), .d(tone));
  song_freq_rom   freq_rom_i   (.a({phrase_code[4], is_highkey, tone[3:0]}), .d(freq));
  song_len_rom    len_rom_i    (.a(tone[5:4]), .d(seed));

  wire gap         = (ticks == 11'h7ff);
  wire step        = ce && gap && (cycle == 2'd0);
  wire next_phrase = step && last_note;
  wire song_loop   = next_phrase && (phrase == LAST_PHRASE);

  always @(posedge clk) begin
    if (rst) begin
      phrase  <= 8'd0;
      note    <= 3'd0;
      cycle   <= 2'd0;
      ticks   <= 11'h7ff;
      counter <= 8'd0;
      speaker <= 1'b0;
    end else begin
      phrase  <= song_loop ? 8'd1 : (phrase + {7'd0, next_phrase});
      note    <= next_phrase ? 3'd7 : (note - {2'd0, step});
      cycle   <= cycle + {1'b0, ce};
      counter <= (ce && (gap || (counter == 8'd0))) ? freq : (counter - {7'd0, ce});
      if (ce) begin
        if (cycle == 2'd3) begin
          ticks <= gap ? seed : {ticks[9:0], ticks[10] ^ ticks[8]};
        end
        speaker <= !gap && (counter != 8'd0) && (counter >= {1'b0, freq[7:1]});
      end
    end
  end

endmodule

`default_nettype wire
