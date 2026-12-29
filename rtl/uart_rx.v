// UART receiver, 8N1, LSB first, each bit sampled once at its centre.
// rxd must already be synchronised to clk. div = clock cycles per bit.
`timescale 1ns / 1ps
module uart_rx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire [15:0] div,
    input  wire        rxd,
    output reg         valid,      // one-cycle pulse, data is good
    output reg  [7:0]  data,
    output reg         frame_err   // one-cycle pulse, stop bit was low
);
    localparam [1:0] S_IDLE = 2'd0, S_START = 2'd1, S_DATA = 2'd2, S_STOP = 2'd3;

    reg [1:0]  state;
    reg [15:0] div_q, cnt;
    reg [2:0]  bit_idx;
    reg        rxd_d;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            div_q     <= 16'd1;
            cnt       <= 16'd0;
            bit_idx   <= 3'd0;
            rxd_d     <= 1'b1;
            valid     <= 1'b0;
            data      <= 8'd0;
            frame_err <= 1'b0;
        end else begin
            rxd_d     <= rxd;
            valid     <= 1'b0;
            frame_err <= 1'b0;

            if (!enable) begin
                state <= S_IDLE;
            end else if (state == S_IDLE) begin
                // Falling edge, so a line stuck low cannot retrigger.
                if (rxd_d && !rxd) begin
                    state <= S_START;
                    div_q <= div;
                    cnt   <= (div >> 1) - 16'd1;
                end
            end else if (cnt != 16'd0) begin
                cnt <= cnt - 16'd1;
            end else begin
                cnt <= div_q - 16'd1;
                case (state)
                    S_START: begin
                        bit_idx <= 3'd0;
                        state   <= rxd ? S_IDLE : S_DATA;   // reject glitches
                    end
                    S_DATA: begin
                        data    <= {rxd, data[7:1]};
                        bit_idx <= bit_idx + 3'd1;
                        if (bit_idx == 3'd7) state <= S_STOP;
                    end
                    default: begin
                        valid     <= rxd;
                        frame_err <= ~rxd;
                        state     <= S_IDLE;
                    end
                endcase
            end
        end
    end
endmodule
