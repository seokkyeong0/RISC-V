// Small synchronous FIFO, first-word fall-through (distributed RAM).
// A push while full is accepted only if a pop happens in the same cycle.
`timescale 1ns / 1ps
module uart_fifo #(
    parameter DEPTH_LOG2 = 4
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       push,
    input  wire [7:0] din,
    input  wire       pop,
    output wire [7:0] dout,
    output wire       empty,
    output wire       full
);
    reg [7:0]          mem [0:(1 << DEPTH_LOG2)-1];
    reg [DEPTH_LOG2:0] wptr, rptr;

    assign empty = (wptr == rptr);
    assign full  = (wptr[DEPTH_LOG2] != rptr[DEPTH_LOG2]) &&
                   (wptr[DEPTH_LOG2-1:0] == rptr[DEPTH_LOG2-1:0]);
    assign dout  = mem[rptr[DEPTH_LOG2-1:0]];

    wire do_pop  = pop & ~empty;
    wire do_push = push & (~full | do_pop);

    always @(posedge clk)
        if (do_push) mem[wptr[DEPTH_LOG2-1:0]] <= din;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wptr <= {(DEPTH_LOG2+1){1'b0}};
            rptr <= {(DEPTH_LOG2+1){1'b0}};
        end else begin
            if (do_push) wptr <= wptr + 1'b1;
            if (do_pop)  rptr <= rptr + 1'b1;
        end
    end
endmodule
