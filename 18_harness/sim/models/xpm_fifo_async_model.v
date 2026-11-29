// xpm_fifo_async_model.v (18_harness, sim only): behavioral xpm_fifo_async for hp2_reader.v
// (fwft, no advanced features), built on fifo_async_fwft_model. wr/rd_rst_busy are held for a few
// cycles after rst like the real macro; rst is synchronous to wr_clk.
`timescale 1ps/1ps
module xpm_fifo_async #(
    parameter FIFO_MEMORY_TYPE = "auto", parameter integer FIFO_WRITE_DEPTH = 16,
    parameter integer WRITE_DATA_WIDTH = 32, parameter integer READ_DATA_WIDTH = 32,
    parameter READ_MODE = "fwft", parameter integer FIFO_READ_LATENCY = 0,
    parameter integer CDC_SYNC_STAGES = 2, parameter integer RELATED_CLOCKS = 0,
    parameter USE_ADV_FEATURES = "0000", parameter ECC_MODE = "no_ecc",
    parameter integer FULL_RESET_VALUE = 1, parameter DOUT_RESET_VALUE = "0"
) (
    input  wire rst, wr_clk, wr_en, rd_clk, rd_en, sleep, injectsbiterr, injectdbiterr,
    input  wire [WRITE_DATA_WIDTH-1:0] din,
    output wire full, wr_rst_busy, empty, rd_rst_busy,
    output wire [READ_DATA_WIDTH-1:0] dout,
    output wire overflow, prog_full, almost_full, wr_ack, underflow, prog_empty, almost_empty, data_valid,
    output wire sbiterr, dbiterr,
    output wire [7:0] wr_data_count, rd_data_count
);
    reg [3:0] wb = 4'hF, rb = 4'hF;
    always @(posedge wr_clk) wb <= rst ? 4'hF : {wb[2:0], 1'b0};
    always @(posedge rd_clk) rb <= rst ? 4'hF : {rb[2:0], 1'b0};
    assign wr_rst_busy = wb[3];
    assign rd_rst_busy = rb[3];
    wire f_full;
    fifo_async_fwft_model #(.WW(WRITE_DATA_WIDTH), .RATIO(1), .DEPTH(FIFO_WRITE_DEPTH), .NAME("xpm")) u (
        .rst(rst), .wr_clk(wr_clk), .wr_en(wr_en & ~wr_rst_busy), .din(din), .full(f_full),
        .almost_full(), .prog_full(), .wr_ack(), .overflow(),
        .rd_clk(rd_clk), .rd_en(rd_en & ~rd_rst_busy), .dout(dout), .valid(), .empty(empty),
        .prog_empty(), .underflow());
    assign full = f_full | wr_rst_busy;
    assign overflow = 1'b0, prog_full = 1'b0, almost_full = 1'b0, wr_ack = 1'b0, underflow = 1'b0;
    assign prog_empty = 1'b0, almost_empty = 1'b0, data_valid = 1'b0, sbiterr = 1'b0, dbiterr = 1'b0;
    assign wr_data_count = 8'd0, rd_data_count = 8'd0;
endmodule
