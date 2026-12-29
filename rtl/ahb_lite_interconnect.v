`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_lite_interconnect : 마스터 1개, 슬레이브 4개 AHB-Lite 인터커넥트
//  (디코더 + 응답 mux + default slave)
//  HADDR/HTRANS/HWRITE/HSIZE/HWDATA 는 마스터에서 모든 슬레이브로 직접 연결한다.
//  HREADY 는 마스터와 모든 슬레이브의 HREADY 입력에 함께 연결한다.
//-----------------------------------------------------------------------------
module ahb_lite_interconnect #(
    parameter [31:0] SRAM_BASE  = 32'h2000_0000, parameter integer SRAM_AW  = 14,
    parameter [31:0] GPIO_BASE  = 32'h4000_0000, parameter integer GPIO_AW  = 12,
    parameter [31:0] TIMER_BASE = 32'h4000_1000, parameter integer TIMER_AW = 12,
    parameter [31:0] UART_BASE  = 32'h4000_2000, parameter integer UART_AW  = 12
) (
    input  wire        HCLK,
    input  wire        HRESETn,
    // 마스터 쪽
    input  wire [31:0] HADDR,
    input  wire [1:0]  HTRANS,
    output wire        HREADY,
    output wire        HRESP,
    output wire [31:0] HRDATA,
    // SRAM
    output wire        HSEL_SRAM,
    input  wire        HREADYOUT_SRAM,
    input  wire        HRESP_SRAM,
    input  wire [31:0] HRDATA_SRAM,
    // GPIO
    output wire        HSEL_GPIO,
    input  wire        HREADYOUT_GPIO,
    input  wire        HRESP_GPIO,
    input  wire [31:0] HRDATA_GPIO,
    // TIMER
    output wire        HSEL_TIMER,
    input  wire        HREADYOUT_TIMER,
    input  wire        HRESP_TIMER,
    input  wire [31:0] HRDATA_TIMER,
    // UART
    output wire        HSEL_UART,
    input  wire        HREADYOUT_UART,
    input  wire        HRESP_UART,
    input  wire [31:0] HRDATA_UART
);
    wire hsel_def, hreadyout_def, hresp_def;

    ahb_decoder #(
        .SRAM_BASE(SRAM_BASE), .SRAM_AW(SRAM_AW),
        .GPIO_BASE(GPIO_BASE), .GPIO_AW(GPIO_AW),
        .TIMER_BASE(TIMER_BASE), .TIMER_AW(TIMER_AW),
        .UART_BASE(UART_BASE), .UART_AW(UART_AW)
    ) u_decoder (
        .HADDR(HADDR),
        .HSEL_SRAM(HSEL_SRAM), .HSEL_GPIO(HSEL_GPIO),
        .HSEL_TIMER(HSEL_TIMER), .HSEL_UART(HSEL_UART),
        .HSEL_DEFAULT(hsel_def)
    );

    ahb_default_slave u_default (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .HSEL(hsel_def), .HTRANS(HTRANS), .HREADY(HREADY),
        .HREADYOUT(hreadyout_def), .HRESP(hresp_def)
    );

    ahb_resp_mux u_mux (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .hsel     ({hsel_def, HSEL_UART, HSEL_TIMER, HSEL_GPIO, HSEL_SRAM}),
        .hreadyout({hreadyout_def, HREADYOUT_UART, HREADYOUT_TIMER, HREADYOUT_GPIO, HREADYOUT_SRAM}),
        .hresp    ({hresp_def, HRESP_UART, HRESP_TIMER, HRESP_GPIO, HRESP_SRAM}),
        .hrdata_sram(HRDATA_SRAM), .hrdata_gpio(HRDATA_GPIO),
        .hrdata_timer(HRDATA_TIMER), .hrdata_uart(HRDATA_UART),
        .HREADY(HREADY), .HRESP(HRESP), .HRDATA(HRDATA)
    );
endmodule
`default_nettype wire
