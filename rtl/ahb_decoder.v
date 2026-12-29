`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_decoder : 주소 페이즈 디코더 (조합 논리)
//  *_AW 는 창 크기의 log2. BASE 는 창 크기로 정렬되어야 한다.
//  어느 창에도 속하지 않으면 HSEL_DEFAULT 가 1이다.
//-----------------------------------------------------------------------------
module ahb_decoder #(
    parameter [31:0] SRAM_BASE  = 32'h2000_0000, parameter integer SRAM_AW  = 14,
    parameter [31:0] GPIO_BASE  = 32'h4000_0000, parameter integer GPIO_AW  = 12,
    parameter [31:0] TIMER_BASE = 32'h4000_1000, parameter integer TIMER_AW = 12,
    parameter [31:0] UART_BASE  = 32'h4000_2000, parameter integer UART_AW  = 12
) (
    input  wire [31:0] HADDR,
    output wire        HSEL_SRAM,
    output wire        HSEL_GPIO,
    output wire        HSEL_TIMER,
    output wire        HSEL_UART,
    output wire        HSEL_DEFAULT
);
    assign HSEL_SRAM    = (HADDR[31:SRAM_AW]  == SRAM_BASE[31:SRAM_AW]);
    assign HSEL_GPIO    = (HADDR[31:GPIO_AW]  == GPIO_BASE[31:GPIO_AW]);
    assign HSEL_TIMER   = (HADDR[31:TIMER_AW] == TIMER_BASE[31:TIMER_AW]);
    assign HSEL_UART    = (HADDR[31:UART_AW]  == UART_BASE[31:UART_AW]);
    assign HSEL_DEFAULT = ~(HSEL_SRAM | HSEL_GPIO | HSEL_TIMER | HSEL_UART);
endmodule
`default_nettype wire
