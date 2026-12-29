// RV32I ALU (combinational)
`timescale 1ns / 1ps
`default_nettype none

module rv32i_alu (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [3:0]  op,      // {alternate, funct3}
    output reg  [31:0] y
);
    localparam ADD  = 4'b0000, SUB  = 4'b1000, SLL = 4'b0001, SLT = 4'b0010,
               SLTU = 4'b0011, XOR_ = 4'b0100, SRL = 4'b0101, SRA = 4'b1101,
               OR_  = 4'b0110, AND_ = 4'b0111;

    always @(*) begin
        case (op)
            ADD:     y = a + b;
            SUB:     y = a - b;
            SLL:     y = a << b[4:0];
            SLT:     y = {31'b0, $signed(a) < $signed(b)};
            SLTU:    y = {31'b0, a < b};
            XOR_:    y = a ^ b;
            SRL:     y = a >> b[4:0];
            SRA:     y = $signed(a) >>> b[4:0];
            OR_:     y = a | b;
            AND_:    y = a & b;
            default: y = 32'b0;
        endcase
    end
endmodule

`default_nettype wire
