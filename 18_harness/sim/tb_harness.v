`timescale 1ns/1ps
// tb_harness (18_harness, make simharness): sys_core + the ARM harness (rtl/harness.v) driven by an
// AXI4-Lite master task (the ARM side of GP0). Same DDR model / gios / UART scaffolding as tb_sys.
// Checks: discovery header + table, unmapped reads 0 / writes ignored / every access answered,
// PERF window, MAILBOX both ways, START at a DDR entry with the boot vector (no gios), the stale
// mailbox scenario from 17 (same region reused: CACHE AUTO=1 must see the new CMD, AUTO=0 must
// show the stale one = the test catches a missing invalidate), I$ invalidate (patched code),
// UART interposer: transparent gios, inject-only command + sniffed reply, merge, TX suppress.
module tb_harness;
    localparam BIT = 16;                   // clk per UART bit
    reg clk = 0, axi_clk = 0, pix_clk = 0;
    always #10   clk = ~clk;               // 50 MHz
    always #5    axi_clk = ~axi_clk;       // 100 MHz
    always #12.5 pix_clk = ~pix_clk;       // 40 MHz
    reg rst = 1, axi_rst = 1, pix_rst = 1;
    reg rxd = 1;
    wire txd;

    wire [0:0] m_awid;
    wire [31:0] m_awaddr;
    wire [7:0] m_awlen;
    wire [2:0] m_awsize;
    wire [1:0] m_awburst;
    wire [0:0] m_awlock;
    wire [3:0] m_awcache;
    wire [2:0] m_awprot;
    wire [3:0] m_awqos;
    wire [0:0] m_awvalid;
    wire [0:0] m_awready;
    wire [63:0] m_wdata;
    wire [7:0] m_wstrb;
    wire [0:0] m_wlast;
    wire [0:0] m_wvalid;
    wire [0:0] m_wready;
    wire [0:0] m_bid;
    wire [1:0] m_bresp;
    wire [0:0] m_bvalid;
    wire [0:0] m_bready;
    wire [0:0] m_arid;
    wire [31:0] m_araddr;
    wire [7:0] m_arlen;
    wire [2:0] m_arsize;
    wire [1:0] m_arburst;
    wire [0:0] m_arlock;
    wire [3:0] m_arcache;
    wire [2:0] m_arprot;
    wire [3:0] m_arqos;
    wire [0:0] m_arvalid;
    wire [0:0] m_arready;
    wire [0:0] m_rid;
    wire [63:0] m_rdata;
    wire [1:0] m_rresp;
    wire [0:0] m_rlast;
    wire [0:0] m_rvalid;
    wire [0:0] m_rready;
    assign m_bid = 1'b0;
    assign m_rid = 1'b0;
    // fold 0x1xxxxxxx into 16 MiB: {a[27], a[22:0]}
    wire [31:0] f_awaddr = {8'd0, m_awaddr[27], m_awaddr[22:0]};
    wire [31:0] f_araddr = {8'd0, m_araddr[27], m_araddr[22:0]};

    // AXI4-Lite master (the ARM side of GP0, after SmartConnect)
    reg  [15:0] h_awaddr = 0, h_araddr = 0;
    reg  [31:0] h_wdata = 0;
    reg         h_awvalid = 0, h_wvalid = 0, h_bready = 0, h_arvalid = 0, h_rready = 0;
    wire        h_awready, h_wready, h_bvalid, h_arready, h_rvalid;
    wire [1:0]  h_bresp, h_rresp;
    wire [31:0] h_rdata;

    sys_core #(.CPU_FREQ(16*115200)) dut (
        .clk(clk), .rst_in(rst), .axi_clk(axi_clk), .axi_rst(axi_rst),
        .pix_clk(pix_clk), .pix_rst(pix_rst), .pix_locked(1'b1),
        .rxd(rxd), .txd(txd), .rx_toggle(), .pf_running(), .uf_sticky(), .cpu_running(),
        .vid_r(), .vid_g(), .vid_b(), .vid_de(), .vid_hs(), .vid_vs(), .frame_tick(),
        .m_axi_awregion(), .m_axi_arregion(),
        .s_axil_awaddr(h_awaddr), .s_axil_awvalid(h_awvalid), .s_axil_awready(h_awready),
        .s_axil_wdata(h_wdata), .s_axil_wstrb(4'hF), .s_axil_wvalid(h_wvalid), .s_axil_wready(h_wready),
        .s_axil_bresp(h_bresp), .s_axil_bvalid(h_bvalid), .s_axil_bready(h_bready),
        .s_axil_araddr(h_araddr), .s_axil_arvalid(h_arvalid), .s_axil_arready(h_arready),
        .s_axil_rdata(h_rdata), .s_axil_rresp(h_rresp), .s_axil_rvalid(h_rvalid), .s_axil_rready(h_rready),
        .m_axi_awid(m_awid),
        .m_axi_awaddr(m_awaddr),
        .m_axi_awlen(m_awlen),
        .m_axi_awsize(m_awsize),
        .m_axi_awburst(m_awburst),
        .m_axi_awlock(m_awlock),
        .m_axi_awcache(m_awcache),
        .m_axi_awprot(m_awprot),
        .m_axi_awqos(m_awqos),
        .m_axi_awvalid(m_awvalid),
        .m_axi_awready(m_awready),
        .m_axi_wdata(m_wdata),
        .m_axi_wstrb(m_wstrb),
        .m_axi_wlast(m_wlast),
        .m_axi_wvalid(m_wvalid),
        .m_axi_wready(m_wready),
        .m_axi_bid(m_bid),
        .m_axi_bresp(m_bresp),
        .m_axi_bvalid(m_bvalid),
        .m_axi_bready(m_bready),
        .m_axi_arid(m_arid),
        .m_axi_araddr(m_araddr),
        .m_axi_arlen(m_arlen),
        .m_axi_arsize(m_arsize),
        .m_axi_arburst(m_arburst),
        .m_axi_arlock(m_arlock),
        .m_axi_arcache(m_arcache),
        .m_axi_arprot(m_arprot),
        .m_axi_arqos(m_arqos),
        .m_axi_arvalid(m_arvalid),
        .m_axi_arready(m_arready),
        .m_axi_rid(m_rid),
        .m_axi_rdata(m_rdata),
        .m_axi_rresp(m_rresp),
        .m_axi_rlast(m_rlast),
        .m_axi_rvalid(m_rvalid),
        .m_axi_rready(m_rready)
    );

    axi4_slave_pipe #(.MEM_AW(24), .RLAT(20), .BLAT(15)) ddr (
        .clk(axi_clk), .rst(axi_rst),
        .s_axi_awaddr(f_awaddr), .s_axi_araddr(f_araddr),
        .s_axi_awlen(m_awlen),
        .s_axi_awsize(m_awsize),
        .s_axi_awvalid(m_awvalid),
        .s_axi_awready(m_awready),
        .s_axi_wdata(m_wdata),
        .s_axi_wstrb(m_wstrb),
        .s_axi_wlast(m_wlast),
        .s_axi_wvalid(m_wvalid),
        .s_axi_wready(m_wready),
        .s_axi_bresp(m_bresp),
        .s_axi_bvalid(m_bvalid),
        .s_axi_bready(m_bready),
        .s_axi_arlen(m_arlen),
        .s_axi_arsize(m_arsize),
        .s_axi_arvalid(m_arvalid),
        .s_axi_arready(m_arready),
        .s_axi_rdata(m_rdata),
        .s_axi_rresp(m_rresp),
        .s_axi_rlast(m_rlast),
        .s_axi_rvalid(m_rvalid),
        .s_axi_rready(m_rready)
    );


    // ---------------- UART receive (from the CPU) ----------------
    reg [8*128-1:0] tail = 0;              // last 128 characters received
    integer nrx = 0;
    reg [7:0] ch;
    integer b;
    initial forever begin
        @(negedge txd);
        repeat (BIT/2) @(posedge clk);
        for (b = 0; b < 8; b = b + 1) begin repeat (BIT) @(posedge clk); ch[b] = txd; end
        repeat (BIT) @(posedge clk);
        tail = {tail[8*127-1:0], ch};
        nrx = nrx + 1;
        if (ch == 8'h0d) ; else $write("%c", ch);
    end
    function has(input [8*128-1:0] t, input [8*16-1:0] pat, input integer n);  // pat = last n chars
        integer i, j; reg ok;
        begin
            has = 0;
            for (i = 0; i + n <= 128; i = i + 1) begin
                ok = 1;
                for (j = 0; j < n; j = j + 1)
                    if (t[8*(i+j) +: 8] != pat[8*j +: 8]) ok = 0;
                if (ok) has = 1;
            end
        end
    endfunction

    // ---------------- UART send (to the CPU) ----------------
    task send_byte(input [7:0] c);
        integer k;
        begin
            rxd = 0; repeat (BIT) @(posedge clk);
            for (k = 0; k < 8; k = k + 1) begin rxd = c[k]; repeat (BIT) @(posedge clk); end
            rxd = 1; repeat (2*BIT) @(posedge clk);
        end
    endtask
    task send_str(input [8*48-1:0] s);
        integer k;
        begin
            for (k = 47; k >= 0; k = k - 1) if (s[8*k +: 8] != 0) send_byte(s[8*k +: 8]);
            send_byte(8'h0d);
        end
    endtask
    reg [7:0]  rs_n;
    reg [15:0] rs_hex;
    function [7:0] hexc(input [3:0] v); hexc = (v < 10) ? ("0" + v) : ("a" + v - 10); endfunction
    task wait_prompt(input integer max_clk);
        integer c;
        begin
            c = 0; tail = 0;
            while (!has(tail, "> ", 2) && c < max_clk) begin @(posedge clk); c = c + 1; end
            if (c >= max_clk) begin $display("\nTB_FAIL: no prompt after %0d clk", max_clk); fails = fails + 1; end
        end
    endtask
    // run a command and check the reply (before the next prompt) contains want (n chars, 0 = no check)
    reg [8*128-1:0] reply;
    task cmd(input [8*48-1:0] s, input [8*16-1:0] want, input integer n, input integer max_clk);
        integer c;
        begin
            tail = 0;
            send_str(s);
            c = 0;
            while (!has(tail, "> ", 2) && c < max_clk) begin @(posedge clk); c = c + 1; end
            reply = tail;
            if (c >= max_clk) begin $display("\nTB_FAIL: '%0s' no prompt", s); fails = fails + 1; end
            else if (n > 0 && !has(reply, want, n)) begin
                $display("\nTB_FAIL: '%0s' reply lacks '%0s'", s, want); fails = fails + 1;
            end
        end
    endtask


    // ---------------- AXI4-Lite master tasks (every access must complete: no hang) ----------------
    integer fails = 0;
    reg [31:0] rd;
    task axw(input [15:0] a, input [31:0] d);
        integer c;
        begin
            @(posedge clk); h_awaddr <= a; h_wdata <= d; h_awvalid <= 1; h_wvalid <= 1; h_bready <= 1;
            c = 0;
            @(posedge clk); while (!(h_awready && h_wready) && c < 1000) begin @(posedge clk); c = c + 1; end
            h_awvalid <= 0; h_wvalid <= 0;
            while (!h_bvalid && c < 1000) begin @(posedge clk); c = c + 1; end
            if (h_bvalid && h_bresp != 2'b00) begin $display("TB_FAIL: bresp %b @%h", h_bresp, a); fails = fails + 1; end
            @(posedge clk); h_bready <= 0;
            if (c >= 1000) begin $display("TB_FAIL: AXI-Lite write hang @%h", a); fails = fails + 1; end
        end
    endtask
    task axr(input [15:0] a);
        integer c;
        begin
            @(posedge clk); h_araddr <= a; h_arvalid <= 1; h_rready <= 1;
            c = 0;
            @(posedge clk); while (!h_arready && c < 1000) begin @(posedge clk); c = c + 1; end
            h_arvalid <= 0;
            while (!h_rvalid && c < 1000) begin @(posedge clk); c = c + 1; end
            rd = h_rdata;
            if (h_rresp != 2'b00) begin $display("TB_FAIL: rresp %b @%h", h_rresp, a); fails = fails + 1; end
            @(posedge clk); h_rready <= 0;
            if (c >= 1000) begin $display("TB_FAIL: AXI-Lite read hang @%h", a); fails = fails + 1; end
        end
    endtask
    task expect_rd(input [15:0] a, input [31:0] v, input [8*40-1:0] what);
        begin
            axr(a);
            if (rd !== v) begin $display("TB_FAIL: %0s @%h = %h, want %h", what, a, rd, v); fails = fails + 1; end
            else $display("  ok %0s @%h = %h", what, a, rd);
        end
    endtask

    // ---------------- DDR backdoor (the ARM's memload path): CPU word at A ----------------
    task ddr_w32(input [31:0] A, input [31:0] v);
        reg [31:0] P, Pw, f; integer i;
        begin
            P  = 32'h1000_0000 | (A & 32'h0FFF_FFFF);
            Pw = (P & ~32'hF) | (32'hC - (P & 32'hC));
            f  = {8'd0, Pw[27], Pw[22:0]};
            for (i = 0; i < 4; i = i + 1) ddr.mem[f + i] = v[8*i +: 8];
        end
    endtask
    reg [31:0] prog [0:15];
    integer k;
    task load_prog;
        begin for (k = 0; k < 16; k = k + 1) ddr_w32(32'h1020_0000 + 4*k, prog[k]); end
    endtask
    localparam ENTRY = 32'h1020_0000, MB = 32'h1021_0000;
    localparam H_RESET = 16'h1000, H_PERF = 16'h2000, H_MBOX = 16'h3000, H_MEM = 16'h4000,
               H_CACHE = 16'h5000, H_UART = 16'h6000;
    // run the program once at ENTRY (START), wait for M2A[1] == 2, check M2A[0]
    task run_once(input [31:0] cmdv, input [31:0] want, input [8*40-1:0] what);
        integer c;
        begin
            axw(H_MBOX + 16'h20, 32'd1);                 // CLEAR mailbox
            axw(H_MBOX + 16'h04, 32'hA2A2_0000 | cmdv);  // A2M[1]
            ddr_w32(MB, cmdv);                            // new CMD in DDR, same region as before
            axw(H_RESET + 16'h0C, ENTRY);                 // START
            c = 0; rd = 0;
            while (rd != 2 && c < 200) begin repeat (100) @(posedge clk); axr(H_MBOX + 16'h14); c = c + 1; end
            if (rd != 2) begin $display("TB_FAIL: %0s: no STATUS=2", what); fails = fails + 1; end
            expect_rd(H_MBOX + 16'h10, want, what);
            expect_rd(H_MBOX + 16'h18, 32'hA2A2_0000 | cmdv, "M2A[2]=A2M[1] (MMIO)");
        end
    endtask
    // UART helpers (harness side)
    reg [8*64-1:0] sn; integer nsn;
    task drain_tx_sniff(input integer max_polls);       // collect sniffed TX bytes into sn
        integer c;
        begin
            c = 0; nsn = 0; sn = 0;
            while (c < max_polls) begin
                axr(H_UART + 16'h10);
                if (rd[31]) begin sn = {sn[8*63-1:0], rd[7:0]}; nsn = nsn + 1; end
                else repeat (40) @(posedge clk);
                c = c + 1;
                if (nsn >= 2 && sn[15:0] == "> ") c = max_polls;
            end
        end
    endtask
    task inject_str(input [8*16-1:0] s);
        integer q;
        begin
            for (q = 15; q >= 0; q = q - 1) if (s[8*q +: 8] != 0) axw(H_UART + 16'h08, s[8*q +: 8]);
            axw(H_UART + 16'h08, 8'h0d);
        end
    endtask
    function sn_has(input [8*16-1:0] pat, input integer n);
        integer i, j; reg ok;
        begin
            sn_has = 0;
            for (i = 0; i + n <= 64; i = i + 1) begin
                ok = 1;
                for (j = 0; j < n; j = j + 1) if (sn[8*(i+j) +: 8] != pat[8*j +: 8]) ok = 0;
                if (ok) sn_has = 1;
            end
        end
    endfunction

    integer nrx0, t0;
    initial begin
        $readmemh("hx_prog.hex", prog);
        if ($test$plusargs("vcd")) begin $dumpfile("harness.vcd"); $dumpvars(0, tb_harness); end
        repeat (20) @(posedge axi_clk); axi_rst = 0;
        repeat (10) @(posedge clk); rst = 0; pix_rst = 0;

        // ---- 1. discovery (works while the legacy reset staging still runs) ----
        $display("[%0t] -- discovery", $time);
        expect_rd(16'h0000, 32'h4852_4E53, "MAGIC");
        expect_rd(16'h0004, 32'h1800_0001, "SHELL_ID");
        expect_rd(16'h0008, 32'h0001_0000, "VERSION");
        expect_rd(16'h000C, 32'd6, "NFEAT");
        expect_rd(16'h0010, 32'h40, "TABLE_OFF");
        expect_rd(16'h0014, 32'd16, "DESC_SIZE");
        expect_rd(16'h0018, 32'h1000, "WINDOW_SIZE");
        for (k = 0; k < 6; k = k + 1) begin
            expect_rd(16'h40 + 16*k,     k + 1, "desc TYPE");
            expect_rd(16'h40 + 16*k + 4, 32'h0001_0000, "desc VERSION");
            expect_rd(16'h40 + 16*k + 8, (k + 1) << 12, "desc BASE");
            expect_rd(16'h40 + 16*k + 12, 32'h1000, "desc SIZE");
        end
        expect_rd(16'h00A0, 0, "past table");
        // ---- 2. unmapped space: reads 0, writes ignored, never hangs ----
        $display("[%0t] -- unmapped", $time);
        axw(16'h0000, 32'hDEAD_BEEF); axw(16'h0100, 32'hDEAD_BEEF); axw(16'h7000, 32'hDEAD_BEEF);
        axw(16'hFFFC, 32'hDEAD_BEEF); axw(16'h1FFC, 32'hDEAD_BEEF); axw(16'h4000, 32'hDEAD_BEEF);
        expect_rd(16'h0000, 32'h4852_4E53, "MAGIC after write");
        expect_rd(16'h0100, 0, "unmapped hdr");
        expect_rd(16'h7000, 0, "unmapped window 7");
        expect_rd(16'hFFFC, 0, "unmapped window F");
        expect_rd(16'h1FFC, 0, "unmapped RESET reg");
        expect_rd(16'h4000, 32'h1000_0000, "MEMLOAD CPU_BASE (ro)");
        expect_rd(16'h400C, 32'h1, "MEMLOAD FLAGS");
        expect_rd(16'h5008, 32'd256, "CACHE LINES");
        expect_rd(16'h500C, 32'd1, "CACHE AUTO default");
        expect_rd(16'h6000, 32'h8, "UART CTRL default");
        expect_rd(16'h6014, 32'd16, "UART BAUD_DIV");
        expect_rd(16'h1008, 32'h4000_0000, "ENTRY default");

        // ---- 3. gios boots through the transparent interposer (host on the pin) ----
        wait (dut.cpu_running);
        $display("[%0t] cpu out of reset", $time);
        wait_prompt(400_000);
        $display("\n[%0t] prompt seen (%0d chars)", $time, nrx);
        axw(H_MBOX + 16'h00, 32'h1234_5678);
        cmd("lw 800000a0",          "12345678", 8, 100_000);         // MIPS reads A2M[0]
        cmd("sw cafef00d 800000bc", "", 0, 100_000);                  // MIPS writes M2A[3]
        expect_rd(H_MBOX + 16'h1C, 32'hCAFE_F00D, "M2A[3] from gios");
        axr(H_UART + 16'h18);
        $display("  UART COUNTS tx=%0d rx=%0d", rd[31:16], rd[15:0]);
        if (rd[15:0] == 0 || rd[31:16] == 0) begin $display("TB_FAIL: sniff counters 0"); fails = fails + 1; end

        // ---- 4. PERF window ----
        $display("[%0t] -- perf", $time);
        expect_rd(H_PERF + 16'h0C, 32'd32, "PERF NCOUNT");
        axw(H_PERF + 16'h04, 31);
        expect_rd(H_PERF + 16'h08, 32'h18FE_0001, "PERF ID (sel 31)");
        axw(H_PERF + 16'h00, 32'h3);                                  // clear + enable
        expect_rd(H_PERF + 16'h00, 32'h2, "PERF CTRL en");
        axw(H_PERF + 16'h04, 0);
        axr(H_PERF + 16'h08); t0 = rd;
        repeat (200) @(posedge clk);
        axr(H_PERF + 16'h08);
        if (rd <= t0) begin $display("TB_FAIL: perf counter 0 not counting (%0d -> %0d)", t0, rd); fails = fails + 1; end
        else $display("  ok counter 0: %0d -> %0d", t0, rd);
        cmd("lw 800000c0", "00000002", 8, 100_000);                   // MIPS sees the ARM's enable

        // ---- 5. START at a DDR entry (boot vector, no gios), the stale-mailbox scenario ----
        $display("[%0t] -- start / cache", $time);
        load_prog;
        run_once(32'd0, 32'h600D_0000, "run1 CMD0");
        expect_rd(H_RESET + 16'h0C, 32'd1, "START count");
        axr(H_CACHE + 16'h04);
        $display("  CACHE STATUS %h", rd);
        if (rd[1] != 1'b1 || rd[31:16] != 16'd1) begin $display("TB_FAIL: cache not invalidated on START"); fails = fails + 1; end
        run_once(32'd3, 32'h600D_0003, "run2 CMD3 same region (AUTO=1)");
        // control: AUTO=0 -> the stale D$ line must show the old CMD (proves the test sees it)
        axw(H_CACHE + 16'h0C, 0);
        run_once(32'd5, 32'h600D_0003, "run3 CMD5 AUTO=0 (stale expected)");
        // explicit invalidate while held, then release with AUTO=0
        axw(H_RESET + 16'h00, 1);
        expect_rd(H_RESET + 16'h00, 1, "CTRL hold");
        axr(H_RESET + 16'h04);
        if (!rd[0]) begin $display("TB_FAIL: STATUS.held"); fails = fails + 1; end
        axw(H_MBOX + 16'h20, 1);
        axw(H_CACHE + 16'h00, 1);
        k = 0; rd = 1;
        while (rd[0] && k < 100) begin axr(H_CACHE + 16'h04); k = k + 1; end
        if (rd[1:0] != 2'b10) begin $display("TB_FAIL: CACHE done %h", rd); fails = fails + 1; end
        axr(H_RESET + 16'h04);
        if (!rd[0]) begin $display("TB_FAIL: still held after command invalidate"); fails = fails + 1; end
        axw(H_RESET + 16'h00, 0);                                     // release (AUTO=0: no second sweep)
        k = 0; rd = 0;
        while (rd != 2 && k < 200) begin repeat (100) @(posedge clk); axr(H_MBOX + 16'h14); k = k + 1; end
        expect_rd(H_MBOX + 16'h10, 32'h600D_0005, "run4 after command invalidate");
        // I$: patch the program (lui 0x700D) in DDR, AUTO=1, START -> new code must run
        axw(H_CACHE + 16'h0C, 1);
        prog[3] = 32'h3c0a_700d; load_prog;
        run_once(32'd6, 32'h700D_0006, "run5 patched code (I$ invalidate)");
        prog[3] = 32'h3c0a_600d; load_prog;

        // ---- 6. back to gios via START 0x40000000 ----
        $display("[%0t] -- restart gios", $time);
        tail = 0;
        axw(H_RESET + 16'h0C, 32'h4000_0000);
        wait_prompt(400_000);
        cmd("lw 800000a0", "00000000", 8, 100_000);

        // ---- 7. UART interposer ----
        $display("[%0t] -- uart interposer", $time);
        axw(H_UART + 16'h00, 32'h18);                                 // clear FIFOs, pass, sniff on
        // inject-only: the ARM types a command, the host pin is blocked
        axw(H_UART + 16'h00, 32'h9);
        nrx0 = nrx; tail = 0;
        inject_str("lw 800000a4");
        drain_tx_sniff(4000);
        $display("  TX sniff (%0d bytes) ok=%0d", nsn, sn_has("a2a20006", 8));
        if (!sn_has("a2a20006", 8)) begin $display("TB_FAIL: injected lw reply not sniffed"); fails = fails + 1; end
        if (nrx == nrx0) begin $display("TB_FAIL: TX not reaching the pin in inject mode"); fails = fails + 1; end
        k = 0;
        axr(H_UART + 16'h0C);
        if (!(rd[31] && rd[7:0] == "l")) begin $display("TB_FAIL: RX sniff first byte %h", rd); fails = fails + 1; end
        // pin blocked: a host byte must not reach the student
        axw(H_UART + 16'h00, 32'h19); axw(H_UART + 16'h00, 32'h9);
        send_byte("x");
        repeat (40 * BIT) @(posedge clk);
        axr(H_UART + 16'h0C);
        if (rd[31]) begin $display("TB_FAIL: pin byte passed in inject-only (%h)", rd); fails = fails + 1; end
        else $display("  ok pin blocked in inject-only");
        // TX suppress + merge: inject a command, the host does not see the reply, then the host types in merge mode
        axw(H_UART + 16'h00, 32'h1E);                                 // merge, TX suppress, sniff, clear
        nrx0 = nrx;
        inject_str("lw 800000a4");
        drain_tx_sniff(4000);
        if (!sn_has("a2a20006", 8)) begin $display("TB_FAIL: merge-mode inject reply"); fails = fails + 1; end
        if (nrx != nrx0) begin $display("TB_FAIL: TX suppress leaked %0d bytes", nrx - nrx0); fails = fails + 1; end
        else $display("  ok TX suppressed (%0d sniffed)", nsn);
        axw(H_UART + 16'h00, 32'h0A);                                 // merge, no suppress
        cmd("lw 800000a4", "a2a20006", 8, 100_000);                   // host through the merge mux
        axr(H_UART + 16'h04);
        $display("  UART STATUS %h", rd);
        if (rd[6]) begin $display("TB_FAIL: merge collision flagged"); fails = fails + 1; end
        // back to transparent
        axw(H_UART + 16'h00, 32'h08);
        cmd("lw 10001014", "", 0, 100_000);
        expect_rd(H_UART + 16'h00, 32'h8, "UART CTRL transparent");

        if (dut.u_adapter.axi_err || dut.u_adapter.bad_cmd) begin
            $display("TB_FAIL: adapter axi_err=%b bad_cmd=%b", dut.u_adapter.axi_err, dut.u_adapter.bad_cmd);
            fails = fails + 1;
        end
        if (fails == 0) $display("\nTB_PASS harness");
        else            $display("\nTB_FAIL harness: %0d failures", fails);
        $finish;
    end
    initial begin #400_000_000; $display("\nTB_FAIL: global timeout"); $finish; end
endmodule
