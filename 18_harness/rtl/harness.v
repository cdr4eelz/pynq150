`timescale 1ns/1ps
// harness.v (18_harness): ARM-visible AXI4-Lite harness on PS M_AXI_GP0, in the MIPS clock domain.
//
// GP0 is clocked by FCLK1 (50 MHz, the same clock as the MIPS system), so the whole harness is
// single-clock: no CDC. The discovery header/table and the per-feature register maps are documented
// in ../../course/harness.md and must stay append-only.
//
//   0x0000 header   MAGIC 'HRNS', SHELL_ID, VERSION, NFEAT, TABLE_OFF, DESC_SIZE, WINDOW_SIZE
//   0x0040 table    NFEAT x {TYPE, VERSION, BASE, SIZE}
//   0x1000 RESET    type 1   hold/release, ENTRY (boot vector), START, status
//   0x2000 PERF     type 2   ARM window on perf_counters (second read port) + control
//   0x3000 MAILBOX  type 3   4 ARM->MIPS + 4 MIPS->ARM words (MIPS MMIO 0x800000A0..BC)
//   0x4000 MEMLOAD  type 4   memory window info (the ARM writes DDR directly)
//   0x5000 CACHE    type 5   I$/D$ tag invalidate (sweep), busy/done, auto-on-release
//   0x6000 UART     type 6   interposer between the Pmod UART pins and the student UART: sniff + inject
//
// AXI-Lite: every request gets an OKAY response, unmapped addresses read 0 and ignore writes.
module harness #(
    parameter CPU_FREQ   = 50_000_000,
    parameter BAUD       = 115200,
    parameter DRAIN_MIN  = 64,
    parameter DRAIN_MAX  = 4096,
    parameter [31:0] SHELL_ID = 32'h1800_0001,
    parameter [31:0] BOOT_DEFAULT = 32'h4000_0000
) (
    input  wire         clk,
    input  wire         rst,
    // AXI4-Lite slave
    input  wire [15:0]  s_awaddr,
    input  wire         s_awvalid,
    output wire         s_awready,
    input  wire [31:0]  s_wdata,
    input  wire [3:0]   s_wstrb,
    input  wire         s_wvalid,
    output wire         s_wready,
    output wire [1:0]   s_bresp,
    output reg          s_bvalid,
    input  wire         s_bready,
    input  wire [15:0]  s_araddr,
    input  wire         s_arvalid,
    output wire         s_arready,
    output reg  [31:0]  s_rdata,
    output wire [1:0]   s_rresp,
    output reg          s_rvalid,
    input  wire         s_rready,
    // RESET / CACHE
    output wire         cpu_hold,       // ORed into the CPU reset
    output wire         cache_block,    // gate cache re/we while the CPU is held (drops 1 clk before release)
    output wire [31:0]  pc_boot,
    output wire         inv,
    output reg  [7:0]   inv_idx,
    input  wire         caches_idle,
    input  wire         rst_cpu_stage,  // legacy power-on staging still holding the CPU
    input  wire         a_ready, axi_err, uf_sticky, hp2_err,
    // MAILBOX
    output wire [127:0] hx_a2m,
    output wire [127:0] hx_m2a,
    input  wire         hx_m2a_we,
    input  wire [1:0]   hx_m2a_idx,
    input  wire [31:0]  hx_m2a_wd,
    // PERF
    output reg  [4:0]   perf_sel2,
    input  wire [31:0]  perf_q2,
    input  wire         perf_en,
    output reg          hx_perf_wr,
    output reg  [2:0]   hx_perf_ctrl,
    // UART interposer (pin side already synchronised in sys_core)
    input  wire         pin_rx,
    output wire         stu_rx,
    input  wire         stu_tx,
    output wire         pin_tx
);
    localparam integer BAUD_DIV = CPU_FREQ / BAUD;
    localparam integer TS_DIV   = (CPU_FREQ / 1000000 > 0) ? CPU_FREQ / 1000000 : 1;
    localparam [31:0] MAGIC = 32'h4852_4E53;   // 'HRNS'
    localparam NFEAT = 6;

    // ---------------- AXI-Lite handshake ----------------
    wire wr_go = s_awvalid && s_wvalid && !s_bvalid && !rst;
    assign s_awready = wr_go;
    assign s_wready  = wr_go;
    assign s_bresp   = 2'b00;
    assign s_rresp   = 2'b00;
    always @(posedge clk) begin
        if (rst) s_bvalid <= 1'b0;
        else if (wr_go) s_bvalid <= 1'b1;
        else if (s_bready) s_bvalid <= 1'b0;
    end
    wire rd_go = s_arvalid && !s_rvalid && !rst;
    assign s_arready = rd_go;

    wire [3:0]  wwin = s_awaddr[15:12];
    wire [9:0]  wreg = s_awaddr[11:2];
    wire [3:0]  rwin = s_araddr[15:12];
    wire [9:0]  rreg = s_araddr[11:2];
    wire [31:0] wd   = s_wdata;
    // write strobe for one register (a macro, not a function: a function in a continuous assignment would
    // only be re-evaluated when its arguments change, i.e. never, in simulation)
`define WSEL(w, r) (wr_go && wwin == (w) && wreg == (r))

    // ---------------- RESET / CACHE state machine ----------------
    localparam S_RUN = 3'd0, S_HOLD = 3'd1, S_DRAIN = 3'd2, S_SWEEP = 3'd3, S_PRE = 3'd4;
    reg [2:0]  st;
    reg        hold_req, after_hold, do_inv, auto_inv, inv_done;
    reg [31:0] entry, start_cnt;
    reg [15:0] inv_cnt;
    reg [12:0] dcnt;
    wire idle_ok = (st == S_RUN) || (st == S_HOLD);
    wire w_ctrl  = `WSEL(4'h1, 10'h000);
    wire w_entry = `WSEL(4'h1, 10'h002);
    wire w_start = `WSEL(4'h1, 10'h003);
    wire w_cinv  = `WSEL(4'h5, 10'h000) && wd[0];
    wire w_cauto = `WSEL(4'h5, 10'h003);
    always @(posedge clk) begin
        if (rst) begin
            st <= S_RUN; hold_req <= 1'b0; after_hold <= 1'b0; do_inv <= 1'b0; auto_inv <= 1'b1;
            inv_done <= 1'b0; entry <= BOOT_DEFAULT; start_cnt <= 32'd0; inv_cnt <= 16'd0; dcnt <= 13'd0;
            inv_idx <= 8'd0;
        end else begin
            if (w_cauto) auto_inv <= wd[0];
            if (w_entry && idle_ok) entry <= wd;
            case (st)
            S_RUN, S_HOLD: begin
                dcnt <= 13'd0; inv_idx <= 8'd0;
                if (w_start) begin
                    entry <= wd; hold_req <= 1'b0; start_cnt <= start_cnt + 32'd1;
                    after_hold <= 1'b0; do_inv <= auto_inv; st <= S_DRAIN;
                end else if (w_cinv) begin
                    after_hold <= (st == S_HOLD); do_inv <= 1'b1; inv_done <= 1'b0; st <= S_DRAIN;
                end else if (w_ctrl) begin
                    hold_req <= wd[0];
                    if (wd[0] && st == S_RUN) st <= S_HOLD;
                    else if (!wd[0] && st == S_HOLD) begin
                        after_hold <= 1'b0; do_inv <= auto_inv; st <= S_DRAIN;
                    end
                end
            end
            S_DRAIN: begin
                dcnt <= dcnt + 13'd1;
                if ((dcnt >= DRAIN_MIN && caches_idle) || dcnt == DRAIN_MAX[12:0]) begin
                    if (do_inv) begin st <= S_SWEEP; inv_done <= 1'b0; end
                    else st <= after_hold ? S_HOLD : S_PRE;
                end
            end
            S_SWEEP: begin
                inv_idx <= inv_idx + 8'd1;
                if (inv_idx == 8'hFF) begin
                    inv_cnt <= inv_cnt + 16'd1; inv_done <= 1'b1;
                    st <= after_hold ? S_HOLD : S_PRE;
                end
            end
            S_PRE: st <= S_RUN;
            default: st <= S_RUN;
            endcase
        end
    end
    assign cpu_hold    = (st != S_RUN);
    assign cache_block = (st == S_HOLD) || (st == S_DRAIN) || (st == S_SWEEP);
    assign inv         = (st == S_SWEEP);
    assign pc_boot     = entry;
    wire   busy        = (st == S_DRAIN) || (st == S_SWEEP) || (st == S_PRE);

    // ---------------- MAILBOX ----------------
    reg [31:0] a2m [0:3];
    reg [31:0] m2a [0:3];
    integer i;
    always @(posedge clk) begin
        if (rst || `WSEL(4'h3, 10'h008)) begin
            for (i = 0; i < 4; i = i + 1) begin a2m[i] <= 32'd0; m2a[i] <= 32'd0; end
        end else begin
            if (wr_go && wwin == 4'h3 && wreg[9:2] == 8'd0) a2m[wreg[1:0]] <= wd;
            if (hx_m2a_we) m2a[hx_m2a_idx] <= hx_m2a_wd;                 // MIPS wins a same-cycle collision
            else if (wr_go && wwin == 4'h3 && wreg[9:2] == 8'd1) m2a[wreg[1:0]] <= wd;
        end
    end
    assign hx_a2m = {a2m[3], a2m[2], a2m[1], a2m[0]};
    assign hx_m2a = {m2a[3], m2a[2], m2a[1], m2a[0]};

    // ---------------- PERF ----------------
    always @(posedge clk) begin
        if (rst) begin perf_sel2 <= 5'd31; hx_perf_wr <= 1'b0; hx_perf_ctrl <= 3'd0; end
        else begin
            hx_perf_wr <= `WSEL(4'h2, 10'h000);
            if (`WSEL(4'h2, 10'h000)) hx_perf_ctrl <= wd[2:0];
            if (`WSEL(4'h2, 10'h001)) perf_sel2 <= wd[4:0];
        end
    end

    // ---------------- UART interposer ----------------
    reg  [1:0] rx_mode;          // 0 pass-through, 1 inject only (pin blocked), 2 merge at byte boundaries
    reg        tx_suppress, sniff_en, collision, inj_ovf;
    wire       u_clr = `WSEL(4'h6, 10'h000) && wd[4];
    reg [15:0] ts, rx_bytes, tx_bytes;
    reg [7:0]  ts_pre;
    always @(posedge clk) begin
        if (rst) begin ts <= 16'd0; ts_pre <= 8'd0; end
        else if (ts_pre == TS_DIV - 1) begin ts_pre <= 8'd0; ts <= ts + 16'd1; end
        else ts_pre <= ts_pre + 8'd1;
    end
    // inject FIFO (64 x 8) -> serializer
    wire       inj_full, inj_empty;
    wire [7:0] inj_q;
    wire       ser_busy, ser_line, pin_busy, ser_load;
    hx_fifo #(.W(8), .AW(6)) u_injf (.clk(clk), .rst(rst || u_clr),
        .push(`WSEL(4'h6, 10'h002) && !inj_full), .din(wd[7:0]), .pop(ser_load), .dout(inj_q),
        .full(inj_full), .empty(inj_empty), .count());
    reg own_inj;                  // merge: the injector owns the student RX line for this frame
    assign ser_load = !inj_empty && !ser_busy &&
                      (rx_mode == 2'd1 || (rx_mode == 2'd2 && !pin_busy && pin_rx));
    hx_uart_tx #(.DIV(BAUD_DIV)) u_ser (.clk(clk), .rst(rst), .load(ser_load), .din(inj_q),
        .line(ser_line), .busy(ser_busy));
    hx_uart_rx #(.DIV(BAUD_DIV)) u_pinrx (.clk(clk), .rst(rst), .line(pin_rx), .stb(), .data(), .busy(pin_busy));
    always @(posedge clk) begin
        if (rst) own_inj <= 1'b0;
        else if (ser_load) own_inj <= 1'b1;
        else if (!ser_busy) own_inj <= 1'b0;
    end
    assign stu_rx = (rx_mode == 2'd0) ? pin_rx :
                    (rx_mode == 2'd1) ? ser_line :
                    (rx_mode == 2'd2) ? (own_inj ? ser_line : pin_rx) : pin_rx;
    assign pin_tx = tx_suppress ? 1'b1 : stu_tx;
    // sniffers: what the student receives, and what the student sends
    wire       rxs_stb, txs_stb;
    wire [7:0] rxs_d, txs_d;
    hx_uart_rx #(.DIV(BAUD_DIV)) u_rxs (.clk(clk), .rst(rst), .line(stu_rx), .stb(rxs_stb), .data(rxs_d), .busy());
    hx_uart_rx #(.DIV(BAUD_DIV)) u_txs (.clk(clk), .rst(rst), .line(stu_tx), .stb(txs_stb), .data(txs_d), .busy());
    wire        rxf_full, rxf_empty, txf_full, txf_empty;
    wire [23:0] rxf_q, txf_q;
    reg         rxf_pop, txf_pop, rxf_ovf, txf_ovf;
    hx_fifo #(.W(24), .AW(8)) u_rxf (.clk(clk), .rst(rst || u_clr), .push(rxs_stb && sniff_en && !rxf_full),
        .din({ts, rxs_d}), .pop(rxf_pop), .dout(rxf_q), .full(rxf_full), .empty(rxf_empty), .count());
    hx_fifo #(.W(24), .AW(8)) u_txf (.clk(clk), .rst(rst || u_clr), .push(txs_stb && sniff_en && !txf_full),
        .din({ts, txs_d}), .pop(txf_pop), .dout(txf_q), .full(txf_full), .empty(txf_empty), .count());
    always @(posedge clk) begin
        if (rst || u_clr) begin
            rx_bytes <= 16'd0; tx_bytes <= 16'd0; rxf_ovf <= 1'b0; txf_ovf <= 1'b0; collision <= 1'b0; inj_ovf <= 1'b0;
        end else begin
            if (rxs_stb) rx_bytes <= rx_bytes + 16'd1;
            if (txs_stb) tx_bytes <= tx_bytes + 16'd1;
            if (rxs_stb && sniff_en && rxf_full) rxf_ovf <= 1'b1;
            if (txs_stb && sniff_en && txf_full) txf_ovf <= 1'b1;
            if (rx_mode == 2'd2 && own_inj && !pin_rx) collision <= 1'b1;   // pin start bit while we own the line
            if (`WSEL(4'h6, 10'h002) && inj_full) inj_ovf <= 1'b1;
        end
        if (rst) begin rx_mode <= 2'd0; tx_suppress <= 1'b0; sniff_en <= 1'b1; end
        else if (`WSEL(4'h6, 10'h000)) begin rx_mode <= wd[1:0]; tx_suppress <= wd[2]; sniff_en <= wd[3]; end
    end

    // ---------------- read mux ----------------
    reg [31:0] rv;
    always @(*) begin
        rv = 32'd0;
        rxf_pop = 1'b0; txf_pop = 1'b0;
        case (rwin)
        4'h0: begin
            if (rreg < 10'h010) case (rreg[3:0])
                4'h0: rv = MAGIC;
                4'h1: rv = SHELL_ID;
                4'h2: rv = 32'h0001_0000;
                4'h3: rv = NFEAT;
                4'h4: rv = 32'h40;
                4'h5: rv = 32'd16;
                4'h6: rv = 32'h1000;
                default: rv = 32'd0;
            endcase
            else if (rreg >= 10'h010 && rreg < 10'h010 + 4 * NFEAT) begin
                case (rreg[1:0])                         // descriptor k = (rreg - 0x10) / 4: TYPE k+1 at window k+1
                    2'd0: rv = {28'd0, rreg[5:2] - 4'd3};     // type = k + 1  (rreg[5:2] = k + 4)
                    2'd1: rv = 32'h0001_0000;
                    2'd2: rv = {16'd0, rreg[5:2] - 4'd3, 12'h000};
                    2'd3: rv = 32'h1000;
                endcase
            end
        end
        4'h1: case (rreg)
            10'h000: rv = {31'd0, hold_req};
            10'h001: rv = {23'd0, st, hp2_err, uf_sticky, axi_err, busy, a_ready, cpu_hold | rst_cpu_stage};
            10'h002: rv = entry;
            10'h003: rv = start_cnt;
            default: rv = 32'd0;
        endcase
        4'h2: case (rreg)
            10'h000: rv = {30'd0, perf_en, 1'b0};
            10'h001: rv = {27'd0, perf_sel2};
            10'h002: rv = perf_q2;
            10'h003: rv = 32'd32;
            default: rv = 32'd0;
        endcase
        4'h3: case (rreg)
            10'h000, 10'h001, 10'h002, 10'h003: rv = a2m[rreg[1:0]];
            10'h004, 10'h005, 10'h006, 10'h007: rv = m2a[rreg[1:0]];
            default: rv = 32'd0;
        endcase
        4'h4: case (rreg)
            10'h000: rv = 32'h1000_0000;     // CPU_BASE: MIPS DDR window
            10'h001: rv = 32'h1000_0000;     // SIZE
            10'h002: rv = 32'h1000_0000;     // ARM physical address of CPU_BASE
            10'h003: rv = 32'h0000_0001;     // FLAGS bit0: 32-bit words are swapped within each 16-byte beat
            10'h004: rv = 32'd32;            // cache line bytes
            default: rv = 32'd0;
        endcase
        4'h5: case (rreg)
            10'h001: rv = {inv_cnt, 14'd0, inv_done, (st == S_SWEEP) || (st == S_DRAIN && do_inv)};
            10'h002: rv = 32'd256;
            10'h003: rv = {31'd0, auto_inv};
            default: rv = 32'd0;
        endcase
        4'h6: case (rreg)
            10'h000: rv = {28'd0, sniff_en, tx_suppress, rx_mode};
            10'h001: rv = {24'd0, inj_ovf, collision, txf_ovf, rxf_ovf, !txf_empty, !rxf_empty, ser_busy | !inj_empty, inj_full};
            10'h003: begin rv = {!rxf_empty, 7'd0, rxf_q}; rxf_pop = rd_go && !rxf_empty; end
            10'h004: begin rv = {!txf_empty, 7'd0, txf_q}; txf_pop = rd_go && !txf_empty; end
            10'h005: rv = BAUD_DIV;
            10'h006: rv = {tx_bytes, rx_bytes};
            10'h007: rv = {16'd0, ts};
            default: rv = 32'd0;
        endcase
        default: rv = 32'd0;
        endcase
    end
    always @(posedge clk) begin
        if (rst) begin s_rvalid <= 1'b0; s_rdata <= 32'd0; end
        else if (rd_go) begin s_rvalid <= 1'b1; s_rdata <= rv; end
        else if (s_rready) s_rvalid <= 1'b0;
    end
`undef WSEL
endmodule

// ---- small helpers ----
module hx_fifo #(parameter W = 8, AW = 6) (
    input  wire clk, rst, push, pop,
    input  wire [W-1:0] din,
    output wire [W-1:0] dout,
    output wire full, empty,
    output wire [AW:0] count
);
    reg [W-1:0] m [0:(1<<AW)-1];
    reg [AW:0] wp, rp;
    always @(posedge clk) begin
        if (rst) begin wp <= 0; rp <= 0; end
        else begin
            if (push && !full) begin m[wp[AW-1:0]] <= din; wp <= wp + 1'b1; end
            if (pop && !empty) rp <= rp + 1'b1;
        end
    end
    assign dout  = m[rp[AW-1:0]];          // first-word fall-through (distributed RAM read)
    assign count = wp - rp;
    assign empty = (wp == rp);
    assign full  = (count == (1 << AW));
endmodule

module hx_uart_rx #(parameter integer DIV = 434) (
    input wire clk, rst, line,
    output reg stb, output reg [7:0] data, output wire busy
);
    reg [15:0] cnt;
    reg [3:0]  bitn;
    reg [1:0]  s;                     // 0 idle, 1 start, 2 data, 3 stop
    assign busy = (s != 2'd0);
    always @(posedge clk) begin
        stb <= 1'b0;
        if (rst) begin s <= 2'd0; cnt <= 16'd0; bitn <= 4'd0; data <= 8'd0; end
        else case (s)
        2'd0: if (!line) begin s <= 2'd1; cnt <= DIV / 2 - 1; end
        2'd1: if (cnt == 0) begin
                  if (!line) begin s <= 2'd2; cnt <= DIV - 1; bitn <= 4'd0; end else s <= 2'd0;
              end else cnt <= cnt - 16'd1;
        2'd2: if (cnt == 0) begin
                  data <= {line, data[7:1]}; cnt <= DIV - 1;
                  if (bitn == 4'd7) s <= 2'd3; bitn <= bitn + 4'd1;
              end else cnt <= cnt - 16'd1;
        2'd3: if (cnt == 0) begin s <= 2'd0; stb <= 1'b1; end   // stop bit sampled (framing not checked)
              else cnt <= cnt - 16'd1;
        endcase
    end
endmodule

module hx_uart_tx #(parameter integer DIV = 434) (
    input wire clk, rst, load, input wire [7:0] din,
    output reg line, output wire busy
);
    reg [15:0] cnt;
    reg [3:0]  n;                     // bit periods left, including the one on the line (start + 8 + stop)
    reg [8:0]  sh;                    // {stop, data} still to send
    assign busy = (n != 4'd0);
    always @(posedge clk) begin
        if (rst) begin line <= 1'b1; n <= 4'd0; cnt <= 16'd0; sh <= 9'h1FF; end
        else if (n == 4'd0) begin
            line <= 1'b1;
            if (load) begin line <= 1'b0; sh <= {1'b1, din}; n <= 4'd10; cnt <= DIV - 1; end
        end else if (cnt == 0) begin
            n <= n - 4'd1; cnt <= DIV - 1;
            if (n != 4'd1) begin line <= sh[0]; sh <= {1'b1, sh[8:1]}; end
        end else cnt <= cnt - 16'd1;
    end
endmodule
