`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_default_slave : 미할당 주소의 유효 전송에 2사이클 ERROR,
//                     IDLE/BUSY 에는 wait 없는 OKAY 로 응답한다.
//-----------------------------------------------------------------------------
module ahb_default_slave (
    input  wire       HCLK,
    input  wire       HRESETn,
    input  wire       HSEL,
    input  wire [1:0] HTRANS,
    input  wire       HREADY,
    output wire       HREADYOUT,
    output wire       HRESP
);
    reg err_1st, err_2nd;

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            err_1st <= 1'b0;
            err_2nd <= 1'b0;
        end else begin
            err_1st <= HSEL & HTRANS[1] & HREADY;
            err_2nd <= err_1st;
        end
    end

    assign HREADYOUT = ~err_1st;
    assign HRESP     = err_1st | err_2nd;
endmodule
`default_nettype wire
