// 32 x 32 register file: 2 asynchronous reads, 1 synchronous write.
// - x0 always reads zero.
// - A read of the register being written this cycle returns the new value
//   (WB -> ID bypass).
// - The array has no reset so that it maps to distributed RAM. The initial
//   block only sets the power-up value; software must not rely on it.
`timescale 1ns / 1ps
`default_nettype none

module rv32i_regfile (
    input  wire        clk,
    input  wire        we,
    input  wire [4:0]  waddr,
    input  wire [31:0] wdata,
    input  wire [4:0]  raddr1,
    output wire [31:0] rdata1,
    input  wire [4:0]  raddr2,
    output wire [31:0] rdata2
);
    reg [31:0] mem [0:31];

    integer i;
    initial for (i = 0; i < 32; i = i + 1) mem[i] = 32'b0;

    always @(posedge clk)
        if (we && waddr != 5'd0) mem[waddr] <= wdata;

    assign rdata1 = (raddr1 == 5'd0)           ? 32'b0 :
                    (we && (waddr == raddr1))  ? wdata : mem[raddr1];
    assign rdata2 = (raddr2 == 5'd0)           ? 32'b0 :
                    (we && (waddr == raddr2))  ? wdata : mem[raddr2];
endmodule

`default_nettype wire
