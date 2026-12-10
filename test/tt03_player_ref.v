// Original TT03 Bad Apple!! player by shadow1229 (github.com/shadow1229/tt03-bad-apple,
// Apache-2.0), kept verbatim as the golden reference for test/compare_tb.v. Only the
// module names are prefixed with tt03_ref_ so it can sit next to the lean src/ player.

`default_nettype wire

module tt03_ref_player(
  input [7:0] io_in,
  output [7:0] io_out
);

  wire clk = io_in[0];
  wire reset = io_in[1];
  wire [4:0] phrase_id_wire;
  wire [31:0] phrase_wire; //freq(4)*len_phrase(8)
  wire [31:0] phrase_wire_2; //freq(4)*len_phrase(8)
  wire [7:0] freq_wire;
  wire [7:0] freq_wire_2;
  wire [7:0] length_wire; 
  wire [7:0] length_wire_2; 
  wire [2:0] n_wire;
  wire [2:0] n_wire_2;   
  reg length_note;
  reg [7:0] length_entry; 
  reg [2:0] n_note;   
  reg [7:0] phrase_address; //8-bit  
  reg [4:0] phrase_id_total; // for triplet note detection
  reg [3:0] phrase_id;
  reg phrase_type;
  reg [31:0] phrase; //freq(4)*len_phrase(8)
  reg [3:0] freq_address; //4-bit
  reg [7:0] freq; 
  reg speaker;
  reg is_highkey;
  reg [1:0] counter_cycle;
  reg [2:0] counter_note; //3-bit
  reg [11:0] ticks;
  reg [7:0] counter;
  assign io_out[0] = speaker;
  assign io_out[1] = ~speaker;

  // simple ripple clock divider
  parameter HIGHKEY_COUNT=129;
  parameter MAX_COUNT=255;
  always @(posedge clk) begin
    if (reset) begin
      phrase_address <=0;
      phrase_id_total <= 0; 
      phrase_id <=0;
      phrase_type <=0; 
      phrase <=0;
      freq_address <=0;
      freq <=0;
      speaker <=0;
      is_highkey <=0;
      counter_cycle <=0;
      counter_note <=0;
      ticks <=0;
      counter <=0;
      length_entry <=0;
      length_note <=0;
      n_note <=0;
    end
    else begin
      counter_cycle <= counter_cycle + 1;
      case(counter_cycle)
        1: begin //get is_highkey, phrase_id 
            if (phrase_address<HIGHKEY_COUNT) begin
                is_highkey <= 0;
            end else begin
                is_highkey <= 1'b1;
            end
            phrase_id_total <= phrase_id_wire[4:0];
            phrase_id <= phrase_id_wire[3:0];
            phrase_type <= phrase_id_wire[4]; //16~18
            //phrase_id <= 4'b1000; //arbitary values
        end
        
        2: begin //get phrase and freq_address
          if (ticks==12'b000000000000) begin
            if (n_note==3'b000) begin 
                    // update n-th note
                    counter_note <= 3'b111;
                    //n_note <= n_wire;
                    // reset frequency_address
                    if (phrase_type==1'b0) begin
                        phrase <= phrase_wire[31:0];
                        freq_address <= phrase_wire[31:28];
                        length_entry <= length_wire[7:0];
                        length_note <= length_wire[7];
                        n_note <= n_wire;
                    end else begin
                        phrase <= phrase_wire_2[31:0];
                        freq_address <= phrase_wire_2[31:28];
                        length_entry <= length_wire_2[7:0];
                        length_note <= length_wire_2[7];
                        n_note <= n_wire_2;
                    end
                    //phrase <=32'h134579AC; //arbitary values
                    //freq_address <=4'h1; //arbitary values
                end else begin
                    counter_note <= counter_note - 1'b1; 
                    n_note <= n_note - 1'b1;
                    //https://verificationguide.com/systemverilog/systemverilog-array-slice/
                    freq_address <= phrase[4*(counter_note -1)+: 4]; //because counter note didn't updated now. cheap trick. test todo 230313 
                    length_note <= length_entry[1*(counter_note -1)+: 1];
                    //phrase = 0x01234567 -> counter_note:0->7 : we will get 7,6,5,4,3,2,1,0
                    //but since counter_note always count down instead of count up, we will get 0,1,2,3,4,5,6,7
                end
            end
        end
        
        3: begin //get frequency
            if (ticks==12'b000000000000) begin
              //138bpm, 8th note: 217.39ms 3000Hz (=12000Hz/4): 0.33s ms ->  652ticks (~12000Hz)
              //138bpm, 16th note: 326 ticks
              // update per-note delay
              if (phrase_type==1'b0) begin
                // reset tone generator
                counter <= freq_wire; 
                freq <= freq_wire;
                if (length_note == 0) begin
                    ticks[11:0] <= 12'b001010001100; //652  8th note
                end else begin
                    ticks[11:0] <= 12'b010100011000; //1304 4th note
                end
              end else begin
                // reset tone generator
                counter <= freq_wire_2; 
                freq <= freq_wire_2;
                if (phrase_id_total == 5'b10111) begin
                    ticks[11:0] <= 12'b000110110011; //435 triplet
                end else begin
                    if (length_note == 0) begin
                        ticks[11:0] <= 12'b000101000110; //326  16th note
                    end else begin
                        ticks[11:0] <= 12'b001010001100; //652  8th note
                    end
                end
              end
                          
            end else begin
                ticks <= ticks - 1'b1;
            end
    
        end
        
        default: begin
          if (n_note==3'b0) begin //phrase should be backward, since counter will be decrease over time, but verilog data indexed backwar
             if (ticks==12'b000000000000) begin
                if (phrase_address<MAX_COUNT) begin
                    phrase_address <= phrase_address + 1'b1;
                end else begin
                    phrase_address <= 0;
                end
             end   

            end
        end        
      endcase  
      // tone frequency divider
      if (ticks==12'b000000000000) begin
          speaker <= 1'b0; //1111: continue note TODO 
      end else begin
        if (counter>0) begin
              counter <= counter - 1'b1;
              speaker <= counter >= (freq/2); 
        end else begin
              counter <= freq;
              speaker <= 1'b0; 
        end
      end
    end
  end
    tt03_ref_phrase_id_db tt03_ref_phrase_id_db(.address(phrase_address), .db_entry(phrase_id_wire)); //freq_address(4) * len_phrase(8)
    tt03_ref_phrase_db tt03_ref_phrase_db(.address(phrase_id), .db_entry(phrase_wire), .length_entry(length_wire), .n_note(n_wire)); //freq_address(4) * len_phrase(8)
    tt03_ref_phrase_db_2 tt03_ref_phrase_db_2(.address(phrase_id), .db_entry(phrase_wire_2), .length_entry(length_wire_2), .n_note(n_wire_2)); // db for fast notes (16th and 8th) 
    tt03_ref_freq_db tt03_ref_freq_db(.address(freq_address), .is_highkey(is_highkey), .db_entry(freq_wire));
    tt03_ref_freq_db_2 tt03_ref_freq_db_2(.address(freq_address), .db_entry(freq_wire_2));
endmodule


module tt03_ref_phrase_id_db ( 
    input wire [7:0] address, 
    output reg [4:0] db_entry 
);
    always @(*) begin
        case(address)
            0: db_entry = 5'b00000;
            1: db_entry = 5'b10011;
            2: db_entry = 5'b10100;
            3: db_entry = 5'b10011;
            4: db_entry = 5'b10101;
            5: db_entry = 5'b10011;
            6: db_entry = 5'b10100;
            7: db_entry = 5'b10011;
            8: db_entry = 5'b10101;
            9: db_entry = 5'b10011;
            10: db_entry = 5'b10100;
            11: db_entry = 5'b10011;
            12: db_entry = 5'b10101;
            13: db_entry = 5'b10011;
            14: db_entry = 5'b10100;
            15: db_entry = 5'b10011;
            16: db_entry = 5'b10011;
            17: db_entry = 5'b10000;
            18: db_entry = 5'b10000;
            19: db_entry = 5'b10000;
            20: db_entry = 5'b10001;
            21: db_entry = 5'b10000;
            22: db_entry = 5'b10000;
            23: db_entry = 5'b10000;
            24: db_entry = 5'b10010;
            25: db_entry = 5'b10000;
            26: db_entry = 5'b10000;
            27: db_entry = 5'b10000;
            28: db_entry = 5'b10001;
            29: db_entry = 5'b10000;
            30: db_entry = 5'b10000;
            31: db_entry = 5'b10000;
            32: db_entry = 5'b10111;
            33: db_entry = 5'b00001;
            34: db_entry = 5'b00010;
            35: db_entry = 5'b00011;
            36: db_entry = 5'b00100;
            37: db_entry = 5'b00001;
            38: db_entry = 5'b00010;
            39: db_entry = 5'b00011;
            40: db_entry = 5'b00101;
            41: db_entry = 5'b00001;
            42: db_entry = 5'b00010;
            43: db_entry = 5'b00011;
            44: db_entry = 5'b00100;
            45: db_entry = 5'b00001;
            46: db_entry = 5'b00010;
            47: db_entry = 5'b00011;
            48: db_entry = 5'b00101;
            49: db_entry = 5'b00110;
            50: db_entry = 5'b00110;
            51: db_entry = 5'b00111;
            52: db_entry = 5'b01000;
            53: db_entry = 5'b00110;
            54: db_entry = 5'b00110;
            55: db_entry = 5'b00111;
            56: db_entry = 5'b01000;
            57: db_entry = 5'b00110;
            58: db_entry = 5'b00110;
            59: db_entry = 5'b00111;
            60: db_entry = 5'b01000;
            61: db_entry = 5'b00110;
            62: db_entry = 5'b01001;
            63: db_entry = 5'b01010;
            64: db_entry = 5'b01011;
            65: db_entry = 5'b00110;
            66: db_entry = 5'b00110;
            67: db_entry = 5'b00111;
            68: db_entry = 5'b01000;
            69: db_entry = 5'b00110;
            70: db_entry = 5'b00110;
            71: db_entry = 5'b00111;
            72: db_entry = 5'b01000;
            73: db_entry = 5'b00110;
            74: db_entry = 5'b00110;
            75: db_entry = 5'b00111;
            76: db_entry = 5'b01000;
            77: db_entry = 5'b00110;
            78: db_entry = 5'b01001;
            79: db_entry = 5'b01010;
            80: db_entry = 5'b01100;
            81: db_entry = 5'b10000;
            82: db_entry = 5'b10000;
            83: db_entry = 5'b10000;
            84: db_entry = 5'b10001;
            85: db_entry = 5'b10000;
            86: db_entry = 5'b10000;
            87: db_entry = 5'b10000;
            88: db_entry = 5'b10010;
            89: db_entry = 5'b10000;
            90: db_entry = 5'b10000;
            91: db_entry = 5'b10000;
            92: db_entry = 5'b10001;
            93: db_entry = 5'b10000;
            94: db_entry = 5'b10000;
            95: db_entry = 5'b10000;
            96: db_entry = 5'b10111;
            97: db_entry = 5'b00001;
            98: db_entry = 5'b00010;
            99: db_entry = 5'b00011;
            100: db_entry = 5'b00100;
            101: db_entry = 5'b00001;
            102: db_entry = 5'b00010;
            103: db_entry = 5'b00011;
            104: db_entry = 5'b00101;
            105: db_entry = 5'b00001;
            106: db_entry = 5'b00010;
            107: db_entry = 5'b00011;
            108: db_entry = 5'b00100;
            109: db_entry = 5'b00001;
            110: db_entry = 5'b00010;
            111: db_entry = 5'b00011;
            112: db_entry = 5'b00101;
            113: db_entry = 5'b00110;
            114: db_entry = 5'b00110;
            115: db_entry = 5'b00111;
            116: db_entry = 5'b01000;
            117: db_entry = 5'b00110;
            118: db_entry = 5'b00110;
            119: db_entry = 5'b00111;
            120: db_entry = 5'b01000;
            121: db_entry = 5'b00110;
            122: db_entry = 5'b00110;
            123: db_entry = 5'b00111;
            124: db_entry = 5'b01000;
            125: db_entry = 5'b00110;
            126: db_entry = 5'b01001;
            127: db_entry = 5'b01010;
            128: db_entry = 5'b01101;
            129: db_entry = 5'b00110;
            130: db_entry = 5'b00110;
            131: db_entry = 5'b00111;
            132: db_entry = 5'b01000;
            133: db_entry = 5'b00110;
            134: db_entry = 5'b00110;
            135: db_entry = 5'b00111;
            136: db_entry = 5'b01000;
            137: db_entry = 5'b00110;
            138: db_entry = 5'b00110;
            139: db_entry = 5'b00111;
            140: db_entry = 5'b01000;
            141: db_entry = 5'b00110;
            142: db_entry = 5'b01001;
            143: db_entry = 5'b01010;
            144: db_entry = 5'b01100;
            145: db_entry = 5'b10110;
            146: db_entry = 5'b10110;
            147: db_entry = 5'b10110;
            148: db_entry = 5'b10110;
            149: db_entry = 5'b10110;
            150: db_entry = 5'b10110;
            151: db_entry = 5'b10110;
            152: db_entry = 5'b10110;
        default:
                db_entry = 5'b00000;
        endcase
    end
endmodule

module tt03_ref_phrase_db ( 
    input wire [3:0] address, 
    output reg [31:0] db_entry,
    output reg [7:0] length_entry, 
    output reg [2:0] n_note 
);
    always @(*) begin
        //length entry: 0: 8th note, 1:4th note
        //['8a#6', '8b6', '8c#6', '8c#7', '8c6', '8d#6', '8d#7', '8d7', '8f#6', '8f#7', '8f6', '8f7', '8g#6', '8p']
        case(address)
            1: begin 
                db_entry = 32'h5A8C0630;
                length_entry = 8'b00001000;
                n_note = 3'b110; //n_note = # of note -1
            end
            2: begin 
                db_entry = 32'h050C8A00;
                length_entry = 8'b11000000;
                n_note = 3'b101; 
            end
            3: begin
                db_entry = 32'h5A8C0C80;
                length_entry = 8'b00001000;
                n_note = 3'b110;
            end
            4: begin
                db_entry = 32'hA5A8A52A; 
                length_entry = 8'b00000000;
                n_note = 3'b111; 
            end
            5: begin
                db_entry = 32'hA8C00000;
                length_entry = 8'b11110000;
                n_note = 3'b011; 
            end
            6: begin
                db_entry = 32'h360C0C00;
                length_entry = 8'b00001000;
                n_note = 3'b110; 
            end
            7: begin
                db_entry = 32'hC8A25250;
                length_entry = 8'b00001000;
                n_note = 3'b110; 
            end
            8: begin
                db_entry = 32'hA8C05030;
                length_entry = 8'b00001000;
                n_note = 3'b110; 
            end
            9: begin
                db_entry = 32'h360C06B0;
                length_entry = 8'b00001000;
                n_note = 3'b110; 
            end
            10: begin
                db_entry = 32'h9B630C00;
                length_entry = 8'b00001000;
                n_note = 3'b110; 
            end
            11: begin
                db_entry = 32'hC8A25030;
                length_entry = 8'b00001000;
                n_note = 3'b110;
            end
            12: begin
                db_entry = 32'hC8A25D00;
                length_entry = 8'b00001100;
                n_note = 3'b101; 
            end
            13: begin
                db_entry = 32'hC8A25170;
                length_entry = 8'b00001000;
                n_note = 3'b110; 
            end
        default: begin
                db_entry = 32'hDDDDDDDD;
                length_entry = 8'b00000000;
                n_note = 3'b111; 
            end    
        endcase
    end
endmodule

module tt03_ref_phrase_db_2 ( 
    input wire [3:0] address, 
    output reg [31:0] db_entry,
    output reg [7:0] length_entry, 
    output reg [2:0] n_note  
);
    always @(*) begin
        //['16c#4', '16d#3', '16d#4', '16f#3', '16f#4', '16g#3', '16g#4', '16p', '16d4','16e4']
        case(address)
            0: begin 
                db_entry = 32'h11272020;
                length_entry = 8'b10000000;
                n_note = 3'b110; //n_note = # of note -1
            end
            1: begin 
                db_entry = 32'h12454600;
                length_entry = 8'b10010000;
                n_note = 3'b101; 
            end
            2: begin 
                db_entry = 32'h54632400;
                length_entry = 8'b10010000;
                n_note = 3'b101; 
            end
            3: begin 
                db_entry = 32'h17177777;
                length_entry = 8'b11110000;
                n_note = 3'b011; 
            end   
            4: begin 
                db_entry = 32'h17111177;
                length_entry = 8'b11000000;
                n_note = 3'b101; 
            end
            5: begin 
                db_entry = 32'h17117777;
                length_entry = 8'b11110000;
                n_note = 3'b011; 
            end 
            6: begin
                db_entry = 32'h89899777;
                length_entry = 8'b01011000;
                n_note = 3'b100;
            end
            7: begin 
                db_entry = 32'h54632400;
                length_entry = 8'b10010000; // this will be ignored, and triplet will be used
                n_note = 3'b101; 
            end
        default: begin
                db_entry = 32'h77777777;
                length_entry = 8'b00000000;
                n_note = 3'b111; 
            end
        endcase
    end
endmodule

module tt03_ref_freq_db ( 
    input wire [3:0] address, 
    input wire is_highkey, 
    output reg [7:0] db_entry 
);
    always @(*) begin
        if (is_highkey==0) begin
            case(address)
                0: db_entry = 8'b00110011;
                1: db_entry = 8'b00110000;
                2: db_entry = 8'b01010110;
                3: db_entry = 8'b00101011;
                4: db_entry = 8'b01011011;
                5: db_entry = 8'b01001101;
                6: db_entry = 8'b00100110;
                7: db_entry = 8'b00101000;
                8: db_entry = 8'b01000000;
                9: db_entry = 8'b00100000;
                10: db_entry = 8'b01000100;
                11: db_entry = 8'b00100010;
                12: db_entry = 8'b00111001;
                13: db_entry = 8'b00000000;
            default:
                    db_entry = 8'b00000000;
            endcase
        end else begin
            case(address)
                0: db_entry = 8'b00110000;
                1: db_entry = 8'b00101101;
                2: db_entry = 8'b01010001;
                3: db_entry = 8'b00101000;
                4: db_entry = 8'b01010110;
                5: db_entry = 8'b01001000;
                6: db_entry = 8'b00100100;
                7: db_entry = 8'b00100110;
                8: db_entry = 8'b00111101;
                9: db_entry = 8'b00011110;
                10: db_entry = 8'b01000000;
                11: db_entry = 8'b00100000;
                12: db_entry = 8'b00110110;
                13: db_entry = 8'b00000000;
            default:
                    db_entry = 8'b00000000;
            endcase
        end
    end
endmodule

module tt03_ref_freq_db_2 ( 
    input wire [3:0] address, 
    output reg [7:0] db_entry 
);
    always @(*) begin
        case(address)
            0: db_entry = 8'b01010110;
            1: db_entry = 8'b10011010;
            2: db_entry = 8'b01001101;
            3: db_entry = 8'b10000001;
            4: db_entry = 8'b01000000;
            5: db_entry = 8'b01110011;
            6: db_entry = 8'b00111001;
            7: db_entry = 8'b00000000;
            8: db_entry = 8'b01010000;
            9: db_entry = 8'b01001000;
        default:
               db_entry = 8'b00000000;
        endcase
    end
endmodule

