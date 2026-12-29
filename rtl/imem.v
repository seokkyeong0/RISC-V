// -----------------------------------------------------------------------------
// imem.v : Instruction memory for the RV32I 5-stage core (read-only, 1 port)
//
//  - Synchronous read, 1-cycle latency. Written for Block RAM inference.
//  - imem_en = 0 holds imem_rdata (pipeline stall).
//  - No reset port: BRAM contents cannot be reset, and wrong-path/reset-time
//    instructions must be killed with a valid bit in the IF/ID register.
//  - Address: byte address. Bits [1:0] are ignored (aligned fetch only) and
//    bits above the memory size are ignored, so out-of-range fetches alias.
//    Base address 0x0000_0000 is a project assumption.
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps

module imem #(
    parameter ADDR_WIDTH = 12,              // word-address bits: 2^12 x 32 = 16 KB
    parameter INIT_FILE  = "imem_init.hex"  // $readmemh file, one 32-bit word per line
) (
    input  wire        clk,
    input  wire        imem_en,     // read enable; 0 = hold output
    input  wire [31:0] imem_addr,   // byte address
    output reg  [31:0] imem_rdata   // instruction, valid after the next clk edge
);

    localparam DEPTH = 1 << ADDR_WIDTH;

    (* rom_style = "block" *) reg [31:0] mem [0:DEPTH-1];

    // For Vivado, INIT_FILE should hold exactly DEPTH lines and no comments
    // (UG901). The NOP fill (addi x0, x0, 0) covers a shorter file in simulation.
    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1)
            mem[i] = 32'h0000_0013;
        $readmemh(INIT_FILE, mem, 0, DEPTH - 1);
    end

    wire [ADDR_WIDTH-1:0] word_addr = imem_addr[ADDR_WIDTH+1:2];

    always @(posedge clk) begin
        if (imem_en)
            imem_rdata <= mem[word_addr];
    end

endmodule
