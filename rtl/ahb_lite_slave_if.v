// AHB-Lite slave front end (zero wait state, always OKAY).
// Latches the address phase and presents it, decoded, during the data phase.
// wr_en / rd_en are high for exactly one cycle per accepted transfer.
`timescale 1ns / 1ps
module ahb_lite_slave_if #(
    parameter ADDR_W = 12
) (
    input  wire              HCLK,
    input  wire              HRESETn,
    input  wire              HSEL,
    input  wire [31:0]       HADDR,
    input  wire [1:0]        HTRANS,
    input  wire              HWRITE,
    input  wire [2:0]        HSIZE,
    input  wire              HREADY,
    output wire              HREADYOUT,
    output wire              HRESP,

    output wire              ap_read,   // address phase: read accepted this cycle
    output reg               wr_en,     // data phase: write
    output reg               rd_en,     // data phase: read
    output reg  [ADDR_W-3:0] word_addr, // data phase: word index
    output reg  [3:0]        byte_en    // data phase: active byte lanes
);
    // NONSEQ/SEQ have HTRANS[1] = 1; IDLE/BUSY are ignored.
    wire accept = HSEL & HREADY & HTRANS[1];

    reg [3:0] lanes;
    always @* begin
        case (HSIZE)
            3'b000:  lanes = 4'b0001 << HADDR[1:0];
            3'b001:  lanes = HADDR[1] ? 4'b1100 : 4'b0011;
            default: lanes = 4'b1111;
        endcase
    end

    assign ap_read   = accept & ~HWRITE;
    assign HREADYOUT = 1'b1;
    assign HRESP     = 1'b0;

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            wr_en     <= 1'b0;
            rd_en     <= 1'b0;
            word_addr <= {(ADDR_W-2){1'b0}};
            byte_en   <= 4'b0000;
        end else begin
            wr_en <= accept & HWRITE;
            rd_en <= accept & ~HWRITE;
            if (accept) begin
                word_addr <= HADDR[ADDR_W-1:2];
                byte_en   <= lanes;
            end
        end
    end
endmodule
