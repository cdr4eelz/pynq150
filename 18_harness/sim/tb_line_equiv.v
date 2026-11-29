`timescale 1ns/1ps
// 14: LineEngine run-merging equivalence test. Two rigs, each a LineEngine feeding a
// ScanLineRunner whose 32-byte masked writes land in a byte framebuffer (4 MB, one frame):
//   rig13 = 13's LineEngine + ScanLineRunner (renamed copies from ../13_gpu_perf, made by the
//           Makefile into sim/run/), one pixel per write
//   rig14 = 14's LineEngine (same-row runs) + ScanLineRunner with SOLID_MASK
// Both draw the same line list (edge cases in all octants, 1-px, 45 deg, chunk boundaries,
// screen edges, max coordinates, proj7's sweeper sets, random lines, random colours including a
// non-zero top byte) under independent random FIFO back-pressure. Per line, the multiset of
// written (address, byte) pairs must match (order-independent hash + byte count), and the final
// framebuffers must be identical. Reports writes and clocks for each rig.
module line_rig #(parameter V = 13, parameter SEED = 1, parameter FULLP = 3) (input clk, input rst);
    reg         LE_color_valid = 0, LE_x0_valid = 0, LE_y0_valid = 0, LE_x1_valid = 0, LE_y1_valid = 0, LE_trigger = 0;
    reg  [31:0] LE_color = 0, LE_frame = 32'h1040_0000;
    reg  [ 9:0] LE_point = 0;
    wire        LE_ready;
    wire        SLR_ready, SLR_valid;
    wire [31:0] SLR_frame, SLR_color_edge, SLR_color_fill;
    wire [ 9:0] SLR_row, SLR_col_start, SLR_col_finish;
    reg         full = 0;
    wire        caf_wren, wdf_wren;
    wire [30:0] caf_addr;
    wire [127:0] wdf_data;
    wire [15:0] wdf_mask;
    generate if (V == 13) begin : g13
        LineEngine13 le (.clk(clk), .rst(rst), .LE_ready(LE_ready), .LE_color_valid(LE_color_valid), .LE_color(LE_color),
            .LE_x0_valid(LE_x0_valid), .LE_y0_valid(LE_y0_valid), .LE_x1_valid(LE_x1_valid), .LE_y1_valid(LE_y1_valid),
            .LE_point(LE_point), .LE_trigger(LE_trigger), .LE_frame(LE_frame),
            .SLR_ready(SLR_ready), .SLR_valid(SLR_valid), .SLR_frame(SLR_frame), .SLR_color_edge(SLR_color_edge),
            .SLR_color_fill(SLR_color_fill), .SLR_row(SLR_row), .SLR_col_start(SLR_col_start), .SLR_col_finish(SLR_col_finish));
        ScanLineRunner13 #(.SLR_COUNT(1)) slr (.clk(clk), .rst(rst), .caf_full(full), .wdf_full(full),
            .caf_wren(caf_wren), .caf_addr(caf_addr), .wdf_wren(wdf_wren), .wdf_data(wdf_data), .wdf_mask(wdf_mask),
            .SLRs_ready(SLR_ready), .SLRs_valid(SLR_valid), .SLRs_frame(SLR_frame), .SLRs_color_edge(SLR_color_edge),
            .SLRs_color_fill(SLR_color_fill), .SLRs_row(SLR_row), .SLRs_col_start(SLR_col_start), .SLRs_col_finish(SLR_col_finish));
    end else begin : g14
        LineEngine le (.clk(clk), .rst(rst), .LE_ready(LE_ready), .LE_color_valid(LE_color_valid), .LE_color(LE_color),
            .LE_x0_valid(LE_x0_valid), .LE_y0_valid(LE_y0_valid), .LE_x1_valid(LE_x1_valid), .LE_y1_valid(LE_y1_valid),
            .LE_point(LE_point), .LE_trigger(LE_trigger), .LE_frame(LE_frame),
            .SLR_ready(SLR_ready), .SLR_valid(SLR_valid), .SLR_frame(SLR_frame), .SLR_color_edge(SLR_color_edge),
            .SLR_color_fill(SLR_color_fill), .SLR_row(SLR_row), .SLR_col_start(SLR_col_start), .SLR_col_finish(SLR_col_finish));
        ScanLineRunner #(.SLR_COUNT(1), .SOLID_MASK(1)) slr (.clk(clk), .rst(rst), .caf_full(full), .wdf_full(full),
            .caf_wren(caf_wren), .caf_addr(caf_addr), .wdf_wren(wdf_wren), .wdf_data(wdf_data), .wdf_mask(wdf_mask),
            .SLRs_ready(SLR_ready), .SLRs_valid(SLR_valid), .SLRs_frame(SLR_frame), .SLRs_color_edge(SLR_color_edge),
            .SLRs_color_fill(SLR_color_fill), .SLRs_row(SLR_row), .SLRs_col_start(SLR_col_start), .SLRs_col_finish(SLR_col_finish));
    end endgenerate
    wire slr_idle = SLR_ready;      // SLR_COUNT=1: ready == SLR in IDLE

    // memory model: a command (caf) is accepted with its first beat, the second beat follows
    reg  [7:0]  fb [0:(1<<22)-1];
    integer     i, seed = SEED, beat = 0;
    reg  [21:0] base;
    reg  [63:0] hash = 0;
    integer     nbytes = 0, writes = 0;
    initial for (i = 0; i < (1<<22); i = i + 1) fb[i] = 8'h00;
    always @(posedge clk) begin
        full <= (($random(seed) & 7) < FULLP);
        if (caf_wren && !full) begin base = {caf_addr[18:0], 3'b000}; beat = 0; writes = writes + 1; end
        if (wdf_wren && !full) begin
            for (i = 0; i < 16; i = i + 1) if (!wdf_mask[i]) begin : wb
                reg [21:0] ad; ad = base + beat*16 + i;
                fb[ad] = wdf_data[8*i +: 8];
                hash = hash + ((({34'd0, ad, wdf_data[8*i +: 8]}) * 64'h9E3779B97F4A7C15) ^ ({42'd0, ad} << 7)); // sum: order-independent
                nbytes = nbytes + 1;
            end
            beat = beat + 1;
        end
    end

    integer cycles = 0, t_end = 0;
    always @(posedge clk) cycles <= cycles + 1;

    task draw(input [31:0] c, input [9:0] x0, input [9:0] y0, input [9:0] x1, input [9:0] y1);
        begin
            while (!(LE_ready && slr_idle && !SLR_valid)) @(posedge clk);
            @(negedge clk); LE_color_valid = 1; LE_color = c;
            @(negedge clk); LE_color_valid = 0; LE_x0_valid = 1; LE_point = x0;
            @(negedge clk); LE_x0_valid = 0; LE_y0_valid = 1; LE_point = y0;
            @(negedge clk); LE_y0_valid = 0; LE_x1_valid = 1; LE_point = x1;
            @(negedge clk); LE_x1_valid = 0; LE_y1_valid = 1; LE_point = y1;
            @(negedge clk); LE_y1_valid = 0; LE_trigger = 1;
            @(negedge clk); LE_trigger = 0;
            @(posedge clk);
            while (!(LE_ready && slr_idle && !SLR_valid)) @(posedge clk);
            t_end = cycles;                 // this rig's own finish (before the join waits for the other)
            repeat (2) @(posedge clk);      // let a last DDR2 beat land
        end
    endtask
endmodule

module tb_line_equiv;
    parameter SEED = 1, NRAND = 2000, FULLP = 3;
    reg clk = 0; always #10 clk = ~clk;
    reg rst = 1;
    line_rig #(.V(13), .SEED(SEED*7+1), .FULLP(FULLP)) r13 (.clk(clk), .rst(rst));
    line_rig #(.V(14), .SEED(SEED*7+3), .FULLP(FULLP)) r14 (.clk(clk), .rst(rst));

    integer n = 0, i, k, x, y, errs = 0, seed = SEED, sx;
    reg [9:0]  L_x0 [0:9999], L_y0 [0:9999], L_x1 [0:9999], L_y1 [0:9999];
    reg [31:0] L_c  [0:9999];
    task add(input integer x0, input integer y0, input integer x1, input integer y1);
        begin
            L_x0[n] = x0; L_y0[n] = y0; L_x1[n] = x1; L_y1[n] = y1;
            L_c[n] = $random(seed); if (n % 3 == 0) L_c[n][31:24] = 8'h00; // mostly proj7-style colours
            n = n + 1;
        end
    endtask

    // watchdog: no single line may take more than 100k clocks
    integer wd = 0, wd_i = -1;
    always @(posedge clk) begin
        if (i !== wd_i) begin wd_i = i; wd = 0; end else wd = wd + 1;
        if (!rst && wd > 100000) begin
            $display("WATCHDOG line %0d: (%0d,%0d)->(%0d,%0d) r13 LE_ready=%b SLR_ready=%b SLR_valid=%b | r14 LE_ready=%b SLR_ready=%b SLR_valid=%b",
                i, L_x0[i], L_y0[i], L_x1[i], L_y1[i], r13.LE_ready, r13.SLR_ready, r13.SLR_valid, r14.LE_ready, r14.SLR_ready, r14.SLR_valid);
            $display("EQUIV_FAIL watchdog"); $finish;
        end
    end
    integer c13s, c14s, w13s, w14s, done13, done14;
    reg [63:0] h13, h14; integer b13, b14, lerrs = 0;
    initial begin
        // edge cases
        add(100,100,100,100); add(0,0,0,0); add(799,599,799,599);           // 1 px
        add(10,10,11,10); add(11,10,10,10); add(10,10,10,11); add(10,11,10,10); // 2 px
        add(0,0,799,0); add(799,0,0,0); add(0,599,799,599); add(0,0,0,599); add(799,599,799,0); // edges
        add(0,0,799,599); add(799,0,0,599); add(0,599,799,0); add(799,599,0,0); // diagonals
        add(100,100,300,300); add(300,300,100,100); add(100,300,300,100); add(300,100,100,300); // 45 deg
        for (k = 0; k < 8; k = k + 1) begin                                   // octants around (400,300)
            add(400,300,400+((k&1)?250:90)*((k&2)?-1:1),300+((k&1)?90:250)*((k&4)?-1:1));
            add(400,300,400+((k&1)?250:249)*((k&2)?-1:1),300+((k&1)?249:250)*((k&4)?-1:1));
        end
        for (k = 0; k < 16; k = k + 1) add(5+k,50+k,12+k+k*3,50+k);         // chunk boundaries (x%8)
        for (k = 1; k < 20; k = k + 1) add(7,200,7+k,201);                   // short shallow runs
        for (k = 1; k < 20; k = k + 1) add(8,220,8+8*k,220+k);               // runs of exactly 8
        add(1023,1023,0,0); add(0,1023,1023,0); add(1000,5,1023,600);       // max coordinates
        add(0,0,1023,1); add(0,0,1,1023); add(512,512,512,512);
        // proj7 sweeper sets: lines (10,9) -> (x,y), x = sweepX-12..+12 step 4, y = 0..592 step 16
        for (sx = 100; sx <= 780; sx = sx + 170)
            for (x = sx - 12; x <= sx + 12; x = x + 4) if (x >= 10 && x < 790)
                for (y = 0; y < 600; y = y + 16) add(10,9,x,y);
        // random lines (screen and full 10-bit range)
        for (k = 0; k < NRAND; k = k + 1)
            if (k % 4 == 3) add($random(seed) & 1023, $random(seed) & 1023, $random(seed) & 1023, $random(seed) & 1023);
            else add(($random(seed) & 1023) % 800, ($random(seed) & 1023) % 600, ($random(seed) & 1023) % 800, ($random(seed) & 1023) % 600);
        $display("lines: %0d", n);
        repeat (5) @(posedge clk); rst = 0; repeat (5) @(posedge clk);
        c13s = 0; c14s = 0; w13s = 0; w14s = 0;
        for (i = 0; i < n; i = i + 1) begin
            done13 = r13.cycles; w13s = r13.writes; done14 = r14.cycles; w14s = r14.writes;
            h13 = r13.hash; b13 = r13.nbytes; h14 = r14.hash; b14 = r14.nbytes;
            fork
                r13.draw(L_c[i], L_x0[i], L_y0[i], L_x1[i], L_y1[i]);
                r14.draw(L_c[i], L_x0[i], L_y0[i], L_x1[i], L_y1[i]);
            join
            if (i % 200 == 0) $display("progress: line %0d/%0d cyc13=%0d cyc14=%0d", i, n, r13.cycles, r14.cycles);
            c13s = c13s + (r13.t_end - done13); c14s = c14s + (r14.t_end - done14);
            if ((r13.hash - h13) !== (r14.hash - h14) || (r13.nbytes - b13) != (r14.nbytes - b14)) begin
                if (lerrs < 10) $display("LINE MISMATCH %0d: (%0d,%0d)->(%0d,%0d) c=%h bytes 13=%0d 14=%0d",
                    i, L_x0[i], L_y0[i], L_x1[i], L_y1[i], L_c[i], r13.nbytes - b13, r14.nbytes - b14);
                lerrs = lerrs + 1;
            end
        end
        // final framebuffer compare:
        for (k = 0; k < (1<<22); k = k + 1) if (r13.fb[k] !== r14.fb[k]) begin
            if (errs < 10) $display("FB MISMATCH byte %h: 13=%h 14=%h", k, r13.fb[k], r14.fb[k]);
            errs = errs + 1;
        end
        $display("13: writes=%0d bytes=%0d draw clocks=%0d", r13.writes, r13.nbytes, c13s);
        $display("14: writes=%0d bytes=%0d draw clocks=%0d (writes %.3fx, clocks %.3fx)", r14.writes, r14.nbytes, c14s,
                 1.0 * r14.writes / r13.writes, 1.0 * c14s / c13s);
        if (errs == 0 && lerrs == 0 && r13.hash == r14.hash && r13.nbytes == r14.nbytes)
             $display("EQUIV_PASS seed %0d: %0d lines, framebuffers identical", SEED, n);
        else $display("EQUIV_FAIL seed %0d: %0d fb bytes differ, %0d lines differ", SEED, errs, lerrs);
        $finish;
    end
endmodule
