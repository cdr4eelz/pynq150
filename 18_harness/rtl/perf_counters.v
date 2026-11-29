`timescale 1ns/1ps
// 13_gpu_perf: memory-system performance counters (clk = FCLK1, 50 MHz).
//
// Read via MMIO (MemMapIO): 0x800000C0 PERF_CTRL  W: bit0 clear (pulse), bit1 enable,
//                                                    bit2 freeze-on-halt (a HALT_VAL write,
//                                                    e.g. proj7's 'q', clears enable)
//                                                 R: {29'b0, foh, enable, 1'b0}
//                           (reset: enable=1, foh=1)
//                           0x800000C4 PERF_SEL   R/W: counter index [4:0]
//                           0x800000C8 PERF_DATA  R: counter[PERF_SEL]
// PERF_DATA lags a PERF_SEL write by 3 clocks (sel reg -> mux reg here -> MemMapIO
// capture reg), so from C put >= 3 instructions between the sw and the lw.
// Every counter is 32 bits, wraps silently, counts only while enabled, and is
// zeroed by clear (enable resets to 1). Index map (also in README):
//   0 CYC          cycles counted
//   1 GPU_BUSY     cycles GPU not ready (gp_status[0] == 0)
//   2 GPU_WREQ     cycles GPU (SLR, bpas path) asserts a write command (waf_wren)
//   3 GPU_WR       GPU write commands accepted (one 32-byte masked write each)
//   4 GPU_ST_PIXF  GPU_WREQ cycles lost to the PixelFeeder (RC picked PIXF)
//   5 GPU_ST_CPU   GPU_WREQ cycles lost to I$/D$/GP-fetch (RC picked INST/DATA/GCMD)
//   6 GPU_ST_GATE  GPU_WREQ cycles the RC picked GPU but ff_full/caf_backlog held it
//   7 GPU_RD       GP command-fetch reads accepted
//   8 PIXF_RD      PixelFeeder reads accepted
//   9 CPU_RD       I$+D$ reads accepted
//  10 CPU_WR       I$+D$ writes accepted
//  11 RC_BACKLOG   cycles caf_backlog (mig_caf prog_full) high
//  12 RC_FFULL     cycles adapter caf_full or wdf_full high
//  13 AXI_WR       write commands into the adapter (= AXI AW bursts)
//  14 AXI_RD       read commands into the adapter (= AXI AR bursts)
//  15 WR_OS_SUM    sum over cycles of writes outstanding (accept -> B seen on clk), bits 31:0
//  16 RD_OS_SUM    sum over cycles of reads outstanding (accept -> RLAST seen on clk), bits 31:0
//                  mean latency [clk] = OS_SUM / count (Little's law); the sums are 48 bits,
//                  high 16 bits at 26/27 (32 bits wrap in ~20 s under proj7 load)
//  17 WR_OS_MAX    peak writes outstanding (includes mig_caf queueing)
//  18 RD_OS_MAX    peak reads outstanding
//  19 FRAMES       PF_FRAME writes (software frame swaps)
//  20 FRAME_LAST   clk cycles between the last two PF_FRAME writes
//  21 FRAME_MAX    max of FRAME_LAST since clear
//  22 VSYNC        display frames (vga_timing frame_tick, synced)
//  23 MISSED       display frames with no PF_FRAME write during them
//  24 GBUSY_LAST   GPU busy cycles between the last two PF_FRAME writes
//  25 GBUSY_MAX    max of GBUSY_LAST since clear
//  26 WR_OS_SUM_HI bits 47:32 of WR_OS_SUM
//  27 RD_OS_SUM_HI bits 47:32 of RD_OS_SUM
//  28 AW_BURSTS    16: HP0 write bursts (AW) issued; mean RC writes per burst = AXI_WR / AW_BURSTS
//                  (15's PF_OS_SUM wrapped at 32 bits within seconds and is gone)
//  29 PF_OS_MAX    15: peak PixelFeeder beats outstanding (PixelFeeder caps it at 32)
//  30 UF_EVENTS    15: display underflows (resyncs); bit 31 = hp2_reader sticky error
//  31 ID           32'h18FE_0001 (18_harness; same counters as 16_wr_bursts, PIXF_RD counts HP2 requests)
// 18: q2/sel2 = an independent read port for the ARM harness PERF window.
module perf_counters (
    input  wire         clk,
    input  wire         rst,
    input  wire         clr,          // pulse
    input  wire         en,
    input  wire [4:0]   sel,
    output reg  [31:0]  q,
    input  wire [4:0]   sel2,         // 18: second read port for the ARM harness (PERF window)
    output reg  [31:0]  q2,
    // events (clk)
    input  wire         gpu_busy,
    input  wire         gpu_waf_wren,
    input  wire [2:0]   rc_access,
    input  wire         rc_gate_full,
    input  wire         rc_caf_wren,  // accepted command (already gated)
    input  wire [2:0]   rc_caf_cmd,
    input  wire         rc_backlog,
    input  wire         rc_ffull,
    input  wire [10:0]  wr_os,
    input  wire [10:0]  rd_os,
    input  wire         pf_write,     // pf_vframe pulse
    input  wire [15:0]  aw_bursts,    // 16: adapter AW burst count (wrapping, clk)
    input  wire         pf_req,       // 15: HP2 read request accepted
    input  wire         pf_beat,      // 15: HP2 128-bit beat delivered
    input  wire         uf_event,     // 15: display underflow
    input  wire         hp2_err,      // 15: hp2_reader sticky error
    // display (pix_clk)
    input  wire         pix_clk,
    input  wire         frame_tick
);
    localparam DATA_A = 3'b001, INST_A = 3'b010, PIXF_A = 3'b101,
               BPAS_A = 3'b110, GCMD_A = 3'b111;

    // frame_tick (pix_clk) -> toggle -> 3FF -> edge on clk
    reg ft_tog = 1'b0;
    always @(posedge pix_clk) if (frame_tick) ft_tog <= ~ft_tog;
    (* ASYNC_REG = "TRUE" *) reg [2:0] ft_s = 3'd0;
    always @(posedge clk) ft_s <= {ft_s[1:0], ft_tog};
    wire vsync = ft_s[2] ^ ft_s[1];

    // register every event once (keeps the RC/adapter nets lightly loaded)
    reg        e_busy, e_wreq, e_st_pixf, e_st_cpu, e_st_gate, e_gwr, e_grd, e_prd,
               e_crd, e_cwr, e_bl, e_ff, e_awr, e_ard, e_pf, e_vs;
    reg [10:0] e_wos, e_ros;
    always @(posedge clk) begin
        e_busy    <= gpu_busy;
        e_wreq    <= gpu_waf_wren;
        e_st_pixf <= gpu_waf_wren && (rc_access == PIXF_A);
        e_st_cpu  <= gpu_waf_wren && ((rc_access == INST_A) || (rc_access == DATA_A) ||
                                      (rc_access == GCMD_A));
        e_st_gate <= gpu_waf_wren && (rc_access == BPAS_A) && rc_gate_full;
        e_gwr     <= rc_caf_wren && (rc_access == BPAS_A);
        e_grd     <= rc_caf_wren && (rc_access == GCMD_A);
        e_prd     <= pf_req;                       // 15: PixelFeeder reads go out HP2
        e_crd     <= rc_caf_wren && ((rc_access == INST_A) || (rc_access == DATA_A)) &&
                     (rc_caf_cmd == 3'b001);
        e_cwr     <= rc_caf_wren && ((rc_access == INST_A) || (rc_access == DATA_A)) &&
                     (rc_caf_cmd == 3'b000);
        e_bl      <= rc_backlog;
        e_ff      <= rc_ffull;
        e_awr     <= rc_caf_wren && (rc_caf_cmd == 3'b000);
        e_ard     <= rc_caf_wren && (rc_caf_cmd == 3'b001);
        e_wos     <= wr_os;
        e_ros     <= rd_os;
        e_pf      <= pf_write;
        e_vs      <= vsync;
    end

    reg [31:0] c [0:25];
    reg [5:0]  pf_os;                   // 15: HP2 beats outstanding
    reg        e_pfreq, e_pfbeat, e_uf;
    reg [31:0] pf_sum, pf_max, uf_cnt;
    always @(posedge clk) begin
        e_pfreq <= pf_req; e_pfbeat <= pf_beat; e_uf <= uf_event;
        if (rst) pf_os <= 6'd0;
        else pf_os <= pf_os + (e_pfreq ? 6'd2 : 6'd0) - (e_pfbeat ? 6'd1 : 6'd0);
    end
    reg [15:0] awb_prev;
    always @(posedge clk) awb_prev <= aw_bursts;
    always @(posedge clk) begin
        if (rst || clr) begin pf_sum <= 32'd0; pf_max <= 32'd0; uf_cnt <= 32'd0; end
        else if (en) begin
            pf_sum <= pf_sum + {16'd0, aw_bursts - awb_prev};   // 16: AW_BURSTS
            if ({26'd0, pf_os} > pf_max) pf_max <= {26'd0, pf_os};
            uf_cnt <= uf_cnt + {31'd0, e_uf};
        end
    end
    reg [15:0] wos_hi, ros_hi;          // WR/RD_OS_SUM bits 47:32
    reg [31:0] f_cur, g_cur;
    reg        pf_seen;
    integer i;
    always @(posedge clk) begin
        if (rst || clr) begin
            for (i = 0; i < 26; i = i + 1) c[i] <= 32'd0;
            f_cur <= 32'd0; g_cur <= 32'd0; pf_seen <= 1'b0; wos_hi <= 16'd0; ros_hi <= 16'd0;
        end else if (en) begin
            c[0]  <= c[0]  + 32'd1;
            c[1]  <= c[1]  + {31'd0, e_busy};
            c[2]  <= c[2]  + {31'd0, e_wreq};
            c[3]  <= c[3]  + {31'd0, e_gwr};
            c[4]  <= c[4]  + {31'd0, e_st_pixf};
            c[5]  <= c[5]  + {31'd0, e_st_cpu};
            c[6]  <= c[6]  + {31'd0, e_st_gate};
            c[7]  <= c[7]  + {31'd0, e_grd};
            c[8]  <= c[8]  + {31'd0, e_prd};
            c[9]  <= c[9]  + {31'd0, e_crd};
            c[10] <= c[10] + {31'd0, e_cwr};
            c[11] <= c[11] + {31'd0, e_bl};
            c[12] <= c[12] + {31'd0, e_ff};
            c[13] <= c[13] + {31'd0, e_awr};
            c[14] <= c[14] + {31'd0, e_ard};
            {wos_hi, c[15]} <= {wos_hi, c[15]} + {37'd0, e_wos};
            {ros_hi, c[16]} <= {ros_hi, c[16]} + {37'd0, e_ros};
            if ({21'd0, e_wos} > c[17]) c[17] <= {21'd0, e_wos};
            if ({21'd0, e_ros} > c[18]) c[18] <= {21'd0, e_ros};
            c[22] <= c[22] + {31'd0, e_vs};
            if (e_vs) begin
                if (!pf_seen) c[23] <= c[23] + 32'd1;
                pf_seen <= e_pf;
            end else if (e_pf) pf_seen <= 1'b1;
            if (e_pf) begin
                c[19] <= c[19] + 32'd1;
                c[20] <= f_cur;
                if (f_cur > c[21]) c[21] <= f_cur;
                c[24] <= g_cur;
                if (g_cur > c[25]) c[25] <= g_cur;
                f_cur <= 32'd1;
                g_cur <= {31'd0, e_busy};
            end else begin
                f_cur <= f_cur + 32'd1;
                g_cur <= g_cur + {31'd0, e_busy};
            end
        end
    end

    function [31:0] rd(input [4:0] k);
        begin
            if (k == 5'd31)      rd = 32'h18FE_0001;     // 18_harness
            else if (k == 5'd28) rd = pf_sum;
            else if (k == 5'd29) rd = pf_max;
            else if (k == 5'd30) rd = {hp2_err, uf_cnt[30:0]};
            else if (k < 5'd26)  rd = c[k];
            else if (k == 5'd26) rd = {16'd0, wos_hi};
            else if (k == 5'd27) rd = {16'd0, ros_hi};
            else                 rd = 32'd0;
        end
    endfunction
    always @(posedge clk) begin
        q  <= rd(sel);
        q2 <= rd(sel2);
    end
endmodule
