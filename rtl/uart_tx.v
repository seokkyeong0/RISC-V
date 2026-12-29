// UART transmitter, 8N1, LSB first. div = clock cycles per bit.
`timescale 1ns / 1ps
module uart_tx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [15:0] div,
    input  wire        start,   // accepted only while !busy
    input  wire [7:0]  data,
    output wire        busy,
    output wire        txd
);
    reg [15:0] div_q, cnt;
    reg [3:0]  bits_left;       // 10 -> 0
    reg [9:0]  shift;           // {stop, data, start}

    assign busy = (bits_left != 4'd0);
    assign txd  = shift[0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_q     <= 16'd1;
            cnt       <= 16'd0;
            bits_left <= 4'd0;
            shift     <= 10'h3FF;
        end else if (!busy) begin
            if (start) begin
                div_q     <= div;
                cnt       <= div - 16'd1;
                bits_left <= 4'd10;
                shift     <= {1'b1, data, 1'b0};
            end
        end else if (cnt != 16'd0) begin
            cnt <= cnt - 16'd1;
        end else begin
            cnt       <= div_q - 16'd1;
            bits_left <= bits_left - 4'd1;
            shift     <= {1'b1, shift[9:1]};
        end
    end
endmodule
