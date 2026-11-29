`timescale 1ns/1ps
// 13: perf_counters unit test. Random event streams (RC access codes, GPU requests,
// outstanding counts, PF writes, display frame ticks on an unrelated pix_clk) drive the
// DUT and a behavioural reference; after each window every counter is read back through
// sel/q (as MMIO would) and compared. Also checks enable-gating, clear, and the ID word.
module tb_perf_counters;
    parameter SEED = 1;
    reg clk = 0, pix_clk = 0;
    always #10 clk = ~clk;            // 50 MHz
    always #12.5 pix_clk = ~pix_clk;  // 40 MHz
    reg rst = 1, clr = 0, en = 1;
    reg [4:0] sel = 0;
    wire [31:0] q;
    reg gpu_busy = 0, gpu_waf_wren = 0, rc_gate_full = 0, rc_caf_wren = 0, rc_backlog = 0, rc_ffull = 0, pf_write = 0;
    reg [2:0] rc_access = 0, rc_caf_cmd = 0;
    reg [10:0] wr_os = 0, rd_os = 0;
    reg frame_tick = 0;
    perf_counters dut (.clk(clk), .rst(rst), .clr(clr), .en(en), .sel(sel), .q(q),
        .gpu_busy(gpu_busy), .gpu_waf_wren(gpu_waf_wren), .rc_access(rc_access),
        .rc_gate_full(rc_gate_full), .rc_caf_wren(rc_caf_wren), .rc_caf_cmd(rc_caf_cmd),
        .rc_backlog(rc_backlog), .rc_ffull(rc_ffull), .wr_os(wr_os), .rd_os(rd_os),
        .pf_write(pf_write), .pix_clk(pix_clk), .frame_tick(frame_tick));

    // display frames: a 1-cycle frame_tick every FT pix clocks
    integer ft_n = 0;
    always @(posedge pix_clk) begin
        ft_n <= (ft_n == 997) ? 0 : ft_n + 1;
        frame_tick <= (ft_n == 997);
    end
    // reference sees vsync when the DUT's synchronizer delivers it (tap the DUT's edge,
    // the CDC itself is a 3FF toggle and is not what this test is about)
    wire vs_ref = dut.vsync;

    reg [31:0] m [0:25];
    reg [31:0] f_cur, g_cur; reg pf_seen; reg [15:0] wh, rh;
    // one-cycle delayed copies (the DUT registers each event once)
    reg d_busy, d_wreq, d_pixf, d_cpu, d_gate, d_gwr, d_grd, d_prd, d_crd, d_cwr, d_bl, d_ff, d_awr, d_ard, d_pf, d_vs;
    reg [10:0] d_wos, d_ros;
    integer i;
    always @(posedge clk) begin
        d_busy <= gpu_busy; d_wreq <= gpu_waf_wren;
        d_pixf <= gpu_waf_wren && rc_access == 3'b101;
        d_cpu  <= gpu_waf_wren && (rc_access == 3'b010 || rc_access == 3'b001 || rc_access == 3'b111);
        d_gate <= gpu_waf_wren && rc_access == 3'b110 && rc_gate_full;
        d_gwr  <= rc_caf_wren && rc_access == 3'b110;
        d_grd  <= rc_caf_wren && rc_access == 3'b111;
        d_prd  <= rc_caf_wren && rc_access == 3'b101;
        d_crd  <= rc_caf_wren && (rc_access == 3'b010 || rc_access == 3'b001) && rc_caf_cmd == 3'b001;
        d_cwr  <= rc_caf_wren && (rc_access == 3'b010 || rc_access == 3'b001) && rc_caf_cmd == 3'b000;
        d_bl <= rc_backlog; d_ff <= rc_ffull;
        d_awr <= rc_caf_wren && rc_caf_cmd == 3'b000;
        d_ard <= rc_caf_wren && rc_caf_cmd == 3'b001;
        d_wos <= wr_os; d_ros <= rd_os; d_pf <= pf_write; d_vs <= vs_ref;
        if (rst || clr) begin
            for (i = 0; i < 26; i = i + 1) m[i] <= 0;
            f_cur <= 0; g_cur <= 0; pf_seen <= 0; wh <= 0; rh <= 0;
        end else if (en) begin
            m[0] <= m[0] + 1;   m[1] <= m[1] + d_busy; m[2] <= m[2] + d_wreq; m[3] <= m[3] + d_gwr;
            m[4] <= m[4] + d_pixf; m[5] <= m[5] + d_cpu; m[6] <= m[6] + d_gate; m[7] <= m[7] + d_grd;
            m[8] <= m[8] + d_prd; m[9] <= m[9] + d_crd; m[10] <= m[10] + d_cwr; m[11] <= m[11] + d_bl;
            m[12] <= m[12] + d_ff; m[13] <= m[13] + d_awr; m[14] <= m[14] + d_ard;
            {wh, m[15]} <= {wh, m[15]} + d_wos; {rh, m[16]} <= {rh, m[16]} + d_ros;
            if (d_wos > m[17]) m[17] <= d_wos;
            if (d_ros > m[18]) m[18] <= d_ros;
            m[22] <= m[22] + d_vs;
            if (d_vs) begin if (!pf_seen) m[23] <= m[23] + 1; pf_seen <= d_pf; end
            else if (d_pf) pf_seen <= 1;
            if (d_pf) begin
                m[19] <= m[19] + 1; m[20] <= f_cur; if (f_cur > m[21]) m[21] <= f_cur;
                m[24] <= g_cur; if (g_cur > m[25]) m[25] <= g_cur;
                f_cur <= 1; g_cur <= d_busy;
            end else begin f_cur <= f_cur + 1; g_cur <= g_cur + d_busy; end
        end
    end

    integer seed = SEED, errs = 0, w, k, pf_gap = 0, pf_period = 1500;
    always @(posedge clk) if (!rst) begin
        gpu_busy     <= ($random(seed) & 7) != 0;
        gpu_waf_wren <= ($random(seed) & 3) != 0;
        rc_access    <= $random(seed);
        rc_gate_full <= ($random(seed) & 3) == 0;
        rc_caf_wren  <= ($random(seed) & 1);
        rc_caf_cmd   <= (($random(seed) & 15) == 0) ? 3'b010 : ($random(seed) & 1);
        rc_backlog   <= ($random(seed) & 7) == 0;
        rc_ffull     <= ($random(seed) & 15) == 0;
        wr_os        <= $random(seed) % 9;
        rd_os        <= $random(seed) % 9;
        // PF writes: roughly every pf_period clocks, sometimes skipped (missed frames)
        pf_gap   <= (pf_gap >= pf_period) ? 0 : pf_gap + 1;
        pf_write <= (pf_gap >= pf_period);
        if (pf_gap >= pf_period) pf_period <= 900 + ($random(seed) & 2047);
    end

    task check_all(input [8*16-1:0] tag);
        begin
            @(negedge clk); en = 0;              // freeze (DUT and model stop together)
            repeat (3) @(posedge clk);
            for (k = 0; k < 26; k = k + 1) begin
                @(negedge clk); sel = k; @(posedge clk); @(negedge clk);
                if (q !== m[k]) begin
                    $display("MISMATCH %0s idx %0d dut=%0d ref=%0d", tag, k, q, m[k]); errs = errs + 1;
                end
            end
            @(negedge clk); sel = 26; @(posedge clk); @(negedge clk);
            if (q !== {16'd0, wh}) begin $display("MISMATCH WR_OS_SUM_HI %0d %0d", q, wh); errs = errs + 1; end
            @(negedge clk); sel = 27; @(posedge clk); @(negedge clk);
            if (q !== {16'd0, rh}) begin $display("MISMATCH RD_OS_SUM_HI %0d %0d", q, rh); errs = errs + 1; end
            @(negedge clk); sel = 31; @(posedge clk); @(negedge clk);
            if (q !== 32'h13FE_0001) begin $display("MISMATCH ID %h", q); errs = errs + 1; end
            $display("%0s: CYC=%0d GPU_WR=%0d FRAMES=%0d VSYNC=%0d MISSED=%0d FRAME_MAX=%0d WR_OS_SUM=%0d (hi %0d) RD hi %0d",
                     tag, m[0], m[3], m[19], m[22], m[23], m[21], m[15], wh, rh);
        end
    endtask

    initial begin
        repeat (5) @(posedge clk); @(negedge clk); rst = 0;
        repeat (10) @(posedge clk); @(negedge clk);
        // preload the 48-bit OS sums just below a 32-bit carry so the high words are exercised
        dut.c[15] = 32'hFFF0_0000; m[15] = 32'hFFF0_0000;
        dut.c[16] = 32'hFFFF_0000; m[16] = 32'hFFFF_0000;
        repeat (40000) @(posedge clk);
        check_all("win1");
        @(negedge clk); en = 1;                  // resume without clear: keeps accumulating
        repeat (30000) @(posedge clk);
        check_all("win2");
        @(negedge clk); clr = 1; en = 1; @(negedge clk); clr = 0;
        repeat (3) @(posedge clk);
        repeat (50000) @(posedge clk);
        check_all("win3");
        if (errs == 0) $display("PERF_PASS seed %0d", SEED); else $display("PERF_FAIL %0d mismatches", errs);
        $finish;
    end
endmodule
