// psg.v -- AY-3-8910 / YM2149 compatible PSG core (clean-room implementation)
//
// Written from the published datasheet behaviour of the AY-3-8910:
//   - 3 square-wave tone channels, 12-bit period, f = clk / (16 * TP)
//   - 1 noise generator, 17-bit LFSR (taps at bits 0 and 3),
//     f = clk / (16 * NP)
//   - 1 envelope generator, 16-bit period, 32 steps per cycle,
//     f_cycle = clk / (256 * EP), with the 16 CONT/ATT/ALT/HOLD shapes
//   - per-channel mixer (tone/noise pass gates) and a 32-entry level DAC
// The level tables follow published hardware measurements of the two
// chips (the AY-3-8910 table pairs adjacent steps; the YM2149 table is
// the smoother one). Select with the ym_mode input.
//
// Interface: present addr/din with wr high for one clock to write a
// register. mix is the unsigned sum of the three channel DAC outputs.

module psg (
    input        clk,
    input        rst_n,
    input        wr,
    input  [3:0] addr,
    input  [7:0] din,
    input        ym_mode,
    output [9:0] mix,
    output [7:0] out_a,
    output [7:0] out_b,
    output [7:0] out_c
);

    // ---------------- register file ----------------
    reg [7:0] regs [0:15];

    function [7:0] reg_mask(input [3:0] a);
        case (a)
            4'd1, 4'd3, 4'd5:        reg_mask = 8'h0F;
            4'd6:                    reg_mask = 8'h1F;
            4'd7:                    reg_mask = 8'h3F;
            4'd8, 4'd9, 4'd10:       reg_mask = 8'h1F;
            4'd13:                   reg_mask = 8'h0F;
            default:                 reg_mask = 8'hFF;
        endcase
    endfunction

    wire [11:0] tp0 = {regs[1][3:0], regs[0]};
    wire [11:0] tp1 = {regs[3][3:0], regs[2]};
    wire [11:0] tp2 = {regs[5][3:0], regs[4]};
    wire [4:0]  np  = regs[6][4:0];
    wire [15:0] ep  = {regs[12], regs[11]};

    wire [11:0] tp0e = (tp0 == 0) ? 12'd1 : tp0;
    wire [11:0] tp1e = (tp1 == 0) ? 12'd1 : tp1;
    wire [11:0] tp2e = (tp2 == 0) ? 12'd1 : tp2;
    wire [4:0]  npe  = (np == 0) ? 5'd1 : np;
    wire [15:0] epe  = (ep == 0) ? 16'd1 : ep;

    // ---------------- /8 prescaler ----------------
    reg [2:0] div8;
    wire tick8 = (div8 == 3'd7);

    // ---------------- tone generators ----------------
    reg [11:0] tcnt0, tcnt1, tcnt2;
    reg edge0, edge1, edge2;

    // ---------------- noise generator ----------------
    reg [16:0] lfsr;
    reg [5:0]  ncnt;
    wire noise_bit = lfsr[0];
    wire lfsr_fb = lfsr[0] ^ lfsr[3];

    // ---------------- envelope generator ----------------
    reg [15:0] ecnt;
    reg [5:0]  eptr;        // 0..31 in use; bit5 appears only transiently
    reg        eface;       // 1 = counting up (attack phase)
    reg        epause;
    reg        econt, eatt, ealt, ehold;

    wire env_boundary = eface ? (eptr[4:0] == 5'd31) : (eptr[4:0] == 5'd0);
    wire eface_next = (ealt ^ ehold) ? ~eface : eface;

    // ---------------- sequential logic ----------------
    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 16; i = i + 1) regs[i] <= 8'd0;
            div8 <= 3'd0;
            tcnt0 <= 12'd0; tcnt1 <= 12'd0; tcnt2 <= 12'd0;
            edge0 <= 1'b0; edge1 <= 1'b0; edge2 <= 1'b0;
            lfsr <= 17'h0FFFF;
            ncnt <= 6'd0;
            ecnt <= 16'd0;
            eptr <= 6'd0; eface <= 1'b1; epause <= 1'b0;
            econt <= 1'b0; eatt <= 1'b0; ealt <= 1'b0; ehold <= 1'b0;
        end else begin
            div8 <= div8 + 3'd1;

            if (wr) begin
                regs[addr] <= din & reg_mask(addr);
                if (addr == 4'd13) begin
                    econt <= din[3]; eatt <= din[2];
                    ealt  <= din[1]; ehold <= din[0];
                    eface <= din[2];
                    eptr  <= din[2] ? 6'd0 : 6'd31;
                    epause <= 1'b0;
                    ecnt  <= 16'd0;
                end
                if (addr == 4'd11 || addr == 4'd12)
                    ecnt <= 16'd0;
            end

            if (tick8) begin
                // tone channels
                if (tcnt0 == tp0e - 12'd1) begin tcnt0 <= 12'd0; edge0 <= ~edge0; end
                else tcnt0 <= tcnt0 + 12'd1;
                if (tcnt1 == tp1e - 12'd1) begin tcnt1 <= 12'd0; edge1 <= ~edge1; end
                else tcnt1 <= tcnt1 + 12'd1;
                if (tcnt2 == tp2e - 12'd1) begin tcnt2 <= 12'd0; edge2 <= ~edge2; end
                else tcnt2 <= tcnt2 + 12'd1;

                // noise: one LFSR shift every 2*NP prescaled ticks,
                // i.e. every 16*NP chip clocks
                if (ncnt == {1'b0, npe} * 2 - 6'd1) begin
                    ncnt <= 6'd0;
                    lfsr <= {lfsr_fb, lfsr[16:1]};
                end else
                    ncnt <= ncnt + 6'd1;

                // envelope: one step every EP prescaled ticks
                if (ecnt == epe - 16'd1) begin
                    ecnt <= 16'd0;
                    if (!epause) begin
                        if (env_boundary) begin
                            if (econt) begin
                                eface <= eface_next;
                                eptr  <= eface_next ? 6'd0 : 6'd31;
                                if (ehold) epause <= 1'b1;
                            end else begin
                                epause <= 1'b1;
                                eptr   <= 6'd0;
                            end
                        end else
                            eptr <= eface ? eptr + 6'd1 : eptr - 6'd1;
                    end
                end else
                    ecnt <= ecnt + 16'd1;
            end
        end
    end

    // ---------------- DAC level tables ----------------
    function [7:0] dac(input [4:0] idx, input ym);
        if (ym) begin
            case (idx)
                5'd0: dac = 8'd0;   5'd1: dac = 8'd1;   5'd2: dac = 8'd1;
                5'd3: dac = 8'd2;   5'd4: dac = 8'd2;   5'd5: dac = 8'd3;
                5'd6: dac = 8'd3;   5'd7: dac = 8'd4;   5'd8: dac = 8'd5;
                5'd9: dac = 8'd6;   5'd10: dac = 8'd7;  5'd11: dac = 8'd9;
                5'd12: dac = 8'd11; 5'd13: dac = 8'd13; 5'd14: dac = 8'd15;
                5'd15: dac = 8'd18; 5'd16: dac = 8'd22; 5'd17: dac = 8'd26;
                5'd18: dac = 8'd31; 5'd19: dac = 8'd37; 5'd20: dac = 8'd45;
                5'd21: dac = 8'd53; 5'd22: dac = 8'd63; 5'd23: dac = 8'd76;
                5'd24: dac = 8'd90; 5'd25: dac = 8'd106; 5'd26: dac = 8'd127;
                5'd27: dac = 8'd151; 5'd28: dac = 8'd180; 5'd29: dac = 8'd214;
                5'd30: dac = 8'd255; 5'd31: dac = 8'd255;
            endcase
        end else begin
            case (idx)
                5'd0: dac = 8'd0;   5'd1: dac = 8'd0;   5'd2: dac = 8'd3;
                5'd3: dac = 8'd3;   5'd4: dac = 8'd4;   5'd5: dac = 8'd4;
                5'd6: dac = 8'd6;   5'd7: dac = 8'd6;   5'd8: dac = 8'd9;
                5'd9: dac = 8'd9;   5'd10: dac = 8'd13; 5'd11: dac = 8'd13;
                5'd12: dac = 8'd18; 5'd13: dac = 8'd18; 5'd14: dac = 8'd29;
                5'd15: dac = 8'd29; 5'd16: dac = 8'd34; 5'd17: dac = 8'd34;
                5'd18: dac = 8'd55; 5'd19: dac = 8'd55; 5'd20: dac = 8'd77;
                5'd21: dac = 8'd77; 5'd22: dac = 8'd98; 5'd23: dac = 8'd98;
                5'd24: dac = 8'd130; 5'd25: dac = 8'd130; 5'd26: dac = 8'd166;
                5'd27: dac = 8'd166; 5'd28: dac = 8'd208; 5'd29: dac = 8'd208;
                5'd30: dac = 8'd255; 5'd31: dac = 8'd255;
            endcase
        end
    endfunction

    // ---------------- mixer ----------------
    wire pass0 = (regs[7][0] | edge0) & (regs[7][3] | noise_bit);
    wire pass1 = (regs[7][1] | edge1) & (regs[7][4] | noise_bit);
    wire pass2 = (regs[7][2] | edge2) & (regs[7][5] | noise_bit);

    wire [4:0] lvl0 = regs[8][4]  ? eptr[4:0] : {regs[8][3:0], 1'b0};
    wire [4:0] lvl1 = regs[9][4]  ? eptr[4:0] : {regs[9][3:0], 1'b0};
    wire [4:0] lvl2 = regs[10][4] ? eptr[4:0] : {regs[10][3:0], 1'b0};

    assign out_a = pass0 ? dac(lvl0, ym_mode) : 8'd0;
    assign out_b = pass1 ? dac(lvl1, ym_mode) : 8'd0;
    assign out_c = pass2 ? dac(lvl2, ym_mode) : 8'd0;
    assign mix = {2'b0, out_a} + {2'b0, out_b} + {2'b0, out_c};

endmodule
