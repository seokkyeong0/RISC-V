// AHB-Lite UART, 8N1, TX and RX FIFOs, programmable baud divisor.
`timescale 1ns / 1ps
module ahb_uart #(
    parameter CLK_HZ          = 100_000_000,
    parameter BAUD            = 115_200,
    parameter FIFO_DEPTH_LOG2 = 4       // 16 bytes each way
) (
    input  wire        HCLK,
    input  wire        HRESETn,
    input  wire        HSEL,
    input  wire [31:0] HADDR,
    input  wire [1:0]  HTRANS,
    input  wire        HWRITE,
    input  wire [2:0]  HSIZE,
    input  wire [31:0] HWDATA,
    input  wire        HREADY,
    output wire        HREADYOUT,
    output reg  [31:0] HRDATA,
    output wire        HRESP,

    input  wire        uart_rxd,       // asynchronous
    output wire        uart_txd,
    output wire        irq             // level
);
    localparam [9:0] A_TXDATA = 10'd0, A_RXDATA = 10'd1, A_STATUS = 10'd2,
                     A_CTRL = 10'd3, A_BAUDDIV = 10'd4;
    localparam integer DIV_RESET = (CLK_HZ + BAUD/2) / BAUD;

    wire       wr_en, rd_en;
    wire [9:0] addr;
    wire [3:0] be;

    ahb_lite_slave_if #(.ADDR_W(12)) u_if (
        .HCLK(HCLK), .HRESETn(HRESETn), .HSEL(HSEL), .HADDR(HADDR),
        .HTRANS(HTRANS), .HWRITE(HWRITE), .HSIZE(HSIZE), .HREADY(HREADY),
        .HREADYOUT(HREADYOUT), .HRESP(HRESP),
        .ap_read(), .wr_en(wr_en), .rd_en(rd_en), .word_addr(addr), .byte_en(be)
    );

    reg        tx_en, rx_en, rx_irq_en, tx_irq_en, loopback;
    reg        rx_ovr, frame_err, tx_ovr;
    reg [15:0] baud_div;

    // ---- RX pin synchroniser (idle high) ----
    (* ASYNC_REG = "TRUE" *) reg rxd_meta, rxd_sync;
    always @(posedge HCLK or negedge HRESETn)
        if (!HRESETn) {rxd_sync, rxd_meta} <= 2'b11;
        else          {rxd_sync, rxd_meta} <= {rxd_meta, uart_rxd};

    // ---- TX path ----
    wire       tx_push = wr_en && (addr == A_TXDATA) && be[0];
    wire       tx_empty, tx_full, tx_busy, txd;
    wire [7:0] tx_byte;
    wire       tx_start = tx_en & ~tx_empty & ~tx_busy;

    uart_fifo #(.DEPTH_LOG2(FIFO_DEPTH_LOG2)) u_tx_fifo (
        .clk(HCLK), .rst_n(HRESETn), .push(tx_push), .din(HWDATA[7:0]),
        .pop(tx_start), .dout(tx_byte), .empty(tx_empty), .full(tx_full)
    );
    uart_tx u_tx (
        .clk(HCLK), .rst_n(HRESETn), .div(baud_div), .start(tx_start),
        .data(tx_byte), .busy(tx_busy), .txd(txd)
    );
    assign uart_txd = txd | loopback;   // pin stays idle in loopback

    // ---- RX path ----
    wire       rx_pop = rd_en && (addr == A_RXDATA) && be[0];
    wire       rx_empty, rx_full, rx_valid, rx_ferr;
    wire [7:0] rx_byte, rx_head;

    uart_rx u_rx (
        .clk(HCLK), .rst_n(HRESETn), .enable(rx_en), .div(baud_div),
        .rxd(loopback ? txd : rxd_sync), .valid(rx_valid), .data(rx_byte),
        .frame_err(rx_ferr)
    );
    uart_fifo #(.DEPTH_LOG2(FIFO_DEPTH_LOG2)) u_rx_fifo (
        .clk(HCLK), .rst_n(HRESETn), .push(rx_valid), .din(rx_byte),
        .pop(rx_pop), .dout(rx_head), .empty(rx_empty), .full(rx_full)
    );

    // ---- Registers ----
    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            tx_en     <= 1'b1;
            rx_en     <= 1'b1;
            rx_irq_en <= 1'b0;
            tx_irq_en <= 1'b0;
            loopback  <= 1'b0;
            rx_ovr    <= 1'b0;
            frame_err <= 1'b0;
            tx_ovr    <= 1'b0;
            baud_div  <= DIV_RESET[15:0];
        end else begin
            if (wr_en) begin
                case (addr)
                    A_STATUS: if (be[0]) begin
                        if (HWDATA[4]) rx_ovr    <= 1'b0;
                        if (HWDATA[5]) frame_err <= 1'b0;
                        if (HWDATA[6]) tx_ovr    <= 1'b0;
                    end
                    A_CTRL: if (be[0])
                        {loopback, tx_irq_en, rx_irq_en, rx_en, tx_en} <= HWDATA[4:0];
                    A_BAUDDIV: begin
                        if (be[0]) baud_div[7:0]  <= HWDATA[7:0];
                        if (be[1]) baud_div[15:8] <= HWDATA[15:8];
                    end
                    default: ;
                endcase
            end
            // Error events win over a simultaneous clear.
            if (rx_valid && rx_full && !rx_pop)  rx_ovr    <= 1'b1;
            if (rx_ferr)                         frame_err <= 1'b1;
            if (tx_push && tx_full && !tx_start) tx_ovr    <= 1'b1;
        end
    end

    always @* begin
        HRDATA = 32'd0;
        if (rd_en) begin
            case (addr)
                A_RXDATA:  HRDATA = rx_empty ? 32'd0 : {23'd0, 1'b1, rx_head};
                A_STATUS:  HRDATA = {25'd0, tx_ovr, frame_err, rx_ovr, rx_full,
                                     ~rx_empty, tx_empty & ~tx_busy, ~tx_full};
                A_CTRL:    HRDATA = {27'd0, loopback, tx_irq_en, rx_irq_en, rx_en, tx_en};
                A_BAUDDIV: HRDATA = {16'd0, baud_div};
                default: ;
            endcase
        end
    end

    assign irq = (rx_irq_en & ~rx_empty) | (tx_irq_en & tx_empty);
endmodule
