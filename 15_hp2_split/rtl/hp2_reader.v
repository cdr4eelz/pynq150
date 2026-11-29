`timescale 1ns/1ps
// hp2_reader (15_hp2_split): PixelFeeder's own read-only AXI4 master on PS7 S_AXI_HP2.
//
// Replaces the RequestController "pixf" client. The clk (FCLK1 50 MHz) side looks exactly like
// the RC pixf port the PixelFeeder wrapper already drives:
//   raf_wren/raf_addr/raf_full  one 32-byte read request (cs150 RC units: byte address >> 3)
//   rdf_wren/rdf_data           two 128-bit beats back per request, one-cycle pulses, in order;
//                               no back-pressure (PixelFeeder reserved room before asking)
// The axi_clk (FCLK0 100 MHz) side issues one INCR burst of 4 x 64 bit (32 bytes) per request at
// BASE + byte address, single ID, so data returns in order. Up to MAX_OS bursts in flight (the HP2
// AFI issuing cap is 8). 64-bit beats are packed {beat1, beat0} into 128 bits exactly as
// rc_axi_fifo_adapter does, so the pixel/word order on screen is unchanged.
//
// CDC: XPM async FIFOs. Request FIFO 16 deep (clk -> axi_clk), data FIFO 64 x 128 (axi_clk -> clk).
// PixelFeeder never has more than MAX_PF_BEATS = 32 beats outstanding, so the data FIFO (64) can
// never fill; rready still follows !full for safety and any overrun sets err.
// Write/read ordering vs the GPU on HP0: none (different DDRC port). Only matters for tearing,
// which the software double buffer + PF_FRAME latch at end of frame already handle.
module hp2_reader #(
    parameter [31:0] BASE   = 32'h1000_0000,
    parameter        WIN_AW = 28,
    parameter        MAX_OS = 8
) (
    input  wire          clk,
    input  wire          rst,            // clk domain, active high
    input  wire          axi_clk,
    input  wire          axi_rst,        // axi_clk domain, active high
    // RC-style pixf port (clk)
    input  wire          raf_wren,
    input  wire [30:0]   raf_addr,       // 8-byte units
    output wire          raf_full,
    output reg           rdf_wren,
    output reg  [127:0]  rdf_data,
    // status (clk)
    output wire          req_acc,        // request accepted (pulse)
    output reg           err,            // sticky: AXI error response or data FIFO overrun
    // AXI4 read master (axi_clk)
    output reg  [31:0]   m_axi_araddr,
    output wire [7:0]    m_axi_arlen,
    output wire [2:0]    m_axi_arsize,
    output wire [1:0]    m_axi_arburst,
    output wire [0:0]    m_axi_arlock,
    output wire [3:0]    m_axi_arcache,
    output wire [2:0]    m_axi_arprot,
    output wire [3:0]    m_axi_arqos,
    output reg           m_axi_arvalid,
    input  wire          m_axi_arready,
    input  wire [63:0]   m_axi_rdata,
    input  wire [1:0]    m_axi_rresp,
    input  wire          m_axi_rlast,
    input  wire          m_axi_rvalid,
    output wire          m_axi_rready
);
    localparam BW = WIN_AW - 5;          // 32-byte block index bits

    assign m_axi_arlen   = 8'd3;
    assign m_axi_arsize  = 3'd3;
    assign m_axi_arburst = 2'b01;
    assign m_axi_arlock  = 1'b0;
    assign m_axi_arcache = 4'b0011;
    assign m_axi_arprot  = 3'b000;
    assign m_axi_arqos   = 4'b0000;

    // ---------------- request FIFO (clk -> axi_clk) ----------------
    wire          rq_full, rq_wbusy, rq_empty, rq_rbusy;
    wire [BW-1:0] rq_dout;
    wire          rq_rd;
    assign raf_full = rq_full | rq_wbusy;
    assign req_acc  = raf_wren & ~raf_full;

    xpm_fifo_async #(
        .FIFO_MEMORY_TYPE("distributed"), .FIFO_WRITE_DEPTH(16), .WRITE_DATA_WIDTH(BW),
        .READ_DATA_WIDTH(BW), .READ_MODE("fwft"), .FIFO_READ_LATENCY(0),
        .CDC_SYNC_STAGES(2), .RELATED_CLOCKS(0), .USE_ADV_FEATURES("0000"),
        .ECC_MODE("no_ecc"), .FULL_RESET_VALUE(1), .DOUT_RESET_VALUE("0")
    ) u_rq (
        .rst(rst), .wr_clk(clk), .wr_en(req_acc), .din(raf_addr[WIN_AW-4:2]),
        .full(rq_full), .wr_rst_busy(rq_wbusy),
        .rd_clk(axi_clk), .rd_en(rq_rd), .dout(rq_dout), .empty(rq_empty), .rd_rst_busy(rq_rbusy),
        .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0),
        .overflow(), .prog_full(), .wr_data_count(), .almost_full(), .wr_ack(),
        .underflow(), .prog_empty(), .rd_data_count(), .almost_empty(), .data_valid(),
        .sbiterr(), .dbiterr());

    // ---------------- AR issue (axi_clk) ----------------
    reg  [4:0] os;                       // bursts in flight
    wire ar_hs   = m_axi_arvalid & m_axi_arready;
    wire r_done  = m_axi_rvalid & m_axi_rready & m_axi_rlast;
    wire ar_free = ~m_axi_arvalid | m_axi_arready;
    assign rq_rd = ~rq_empty & ~rq_rbusy & ar_free & (os < MAX_OS) & ~axi_rst;

    always @(posedge axi_clk) begin
        if (axi_rst) begin
            m_axi_arvalid <= 1'b0;
            m_axi_araddr  <= 32'd0;
            os            <= 5'd0;
        end else begin
            if (ar_hs) m_axi_arvalid <= 1'b0;
            if (rq_rd) begin
                m_axi_arvalid <= 1'b1;
                m_axi_araddr  <= BASE + {{(32-WIN_AW){1'b0}}, rq_dout, 5'b00000};
            end
            os <= os + (rq_rd ? 5'd1 : 5'd0) - (r_done ? 5'd1 : 5'd0);
        end
    end

    // ---------------- R packing + data FIFO (axi_clk -> clk) ----------------
    wire         df_full, df_wbusy, df_empty, df_rbusy;
    wire         df_rd;
    wire [127:0] df_dout;
    reg          rbeat;
    reg  [63:0]  r_lo;
    reg          df_wr;
    reg  [127:0] df_din;
    reg          err_a;
    assign m_axi_rready = ~df_full & ~df_wbusy;

    always @(posedge axi_clk) begin
        if (axi_rst) begin
            rbeat <= 1'b0; r_lo <= 64'd0; df_wr <= 1'b0; df_din <= 128'd0; err_a <= 1'b0;
        end else begin
            df_wr <= 1'b0;
            if (m_axi_rvalid & m_axi_rready) begin
                if (m_axi_rresp != 2'b00) err_a <= 1'b1;
                rbeat <= ~rbeat;
                if (!rbeat) r_lo <= m_axi_rdata;
                else begin
                    df_din <= {m_axi_rdata, r_lo};
                    df_wr  <= 1'b1;
                end
            end
            if (df_wr & df_full) err_a <= 1'b1;
        end
    end

    xpm_fifo_async #(
        .FIFO_MEMORY_TYPE("block"), .FIFO_WRITE_DEPTH(64), .WRITE_DATA_WIDTH(128),
        .READ_DATA_WIDTH(128), .READ_MODE("fwft"), .FIFO_READ_LATENCY(0),
        .CDC_SYNC_STAGES(2), .RELATED_CLOCKS(0), .USE_ADV_FEATURES("0000"),
        .ECC_MODE("no_ecc"), .FULL_RESET_VALUE(1), .DOUT_RESET_VALUE("0")
    ) u_df (
        .rst(axi_rst), .wr_clk(axi_clk), .wr_en(df_wr), .din(df_din),
        .full(df_full), .wr_rst_busy(df_wbusy),
        .rd_clk(clk), .rd_en(df_rd), .dout(df_dout), .empty(df_empty), .rd_rst_busy(df_rbusy),
        .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0),
        .overflow(), .prog_full(), .wr_data_count(), .almost_full(), .wr_ack(),
        .underflow(), .prog_empty(), .rd_data_count(), .almost_empty(), .data_valid(),
        .sbiterr(), .dbiterr());

    assign df_rd = ~df_empty & ~df_rbusy;
    always @(posedge clk) begin
        rdf_wren <= df_rd & ~rst;
        if (df_rd) rdf_data <= df_dout;
    end

    // err (axi_clk) -> clk, sticky
    (* ASYNC_REG = "TRUE" *) reg [1:0] err_s;
    always @(posedge clk) begin
        err_s <= {err_s[0], err_a};
        if (rst) err <= 1'b0; else if (err_s[1]) err <= 1'b1;
    end
endmodule
