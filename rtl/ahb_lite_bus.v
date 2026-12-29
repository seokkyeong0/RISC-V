`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_lite_bus : CPU 데이터 포트부터 슬레이브 포트까지의 버스 최상위
//  (dmem 어댑터 + 마스터 브리지 + 인터커넥트). SoC top 에서는 이 모듈을 쓴다.
//-----------------------------------------------------------------------------
module ahb_lite_bus #(
    parameter [31:0] SRAM_BASE  = 32'h2000_0000, parameter integer SRAM_AW  = 14,
    parameter [31:0] GPIO_BASE  = 32'h4000_0000, parameter integer GPIO_AW  = 12,
    parameter [31:0] TIMER_BASE = 32'h4000_1000, parameter integer TIMER_AW = 12,
    parameter [31:0] UART_BASE  = 32'h4000_2000, parameter integer UART_AW  = 12
) (
    input  wire        HCLK,
    input  wire        HRESETn,
    // CPU 데이터 포트
    input  wire        dmem_req,
    input  wire        dmem_we,
    input  wire [1:0]  dmem_size,
    input  wire [31:0] dmem_addr,
    input  wire [31:0] dmem_wdata,
    output wire [31:0] dmem_rdata,
    output wire        dmem_ready,
    output wire        dmem_err,
    // 모든 슬레이브 공통
    output wire [31:0] HADDR,
    output wire [1:0]  HTRANS,
    output wire        HWRITE,
    output wire [2:0]  HSIZE,
    output wire [2:0]  HBURST,
    output wire [3:0]  HPROT,
    output wire        HMASTLOCK,
    output wire [31:0] HWDATA,
    output wire        HREADY,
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
    wire        req_valid, req_ready, rsp_valid, rsp_err, HRESP;
    wire [31:0] rsp_rdata, HRDATA;

    ahb_dmem_adapter u_adapter (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .dmem_req(dmem_req), .dmem_ready(dmem_ready),
        .dmem_err(dmem_err), .dmem_rdata(dmem_rdata),
        .req_valid(req_valid), .req_ready(req_ready),
        .rsp_valid(rsp_valid), .rsp_err(rsp_err), .rsp_rdata(rsp_rdata)
    );

    ahb_master_bridge u_bridge (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .req_valid(req_valid), .req_we(dmem_we), .req_size(dmem_size),
        .req_addr(dmem_addr), .req_wdata(dmem_wdata), .req_ready(req_ready),
        .rsp_valid(rsp_valid), .rsp_rdata(rsp_rdata), .rsp_err(rsp_err),
        .HADDR(HADDR), .HTRANS(HTRANS), .HWRITE(HWRITE), .HSIZE(HSIZE),
        .HBURST(HBURST), .HPROT(HPROT), .HMASTLOCK(HMASTLOCK), .HWDATA(HWDATA),
        .HRDATA(HRDATA), .HREADY(HREADY), .HRESP(HRESP)
    );

    ahb_lite_interconnect #(
        .SRAM_BASE(SRAM_BASE), .SRAM_AW(SRAM_AW),
        .GPIO_BASE(GPIO_BASE), .GPIO_AW(GPIO_AW),
        .TIMER_BASE(TIMER_BASE), .TIMER_AW(TIMER_AW),
        .UART_BASE(UART_BASE), .UART_AW(UART_AW)
    ) u_interconnect (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .HADDR(HADDR), .HTRANS(HTRANS),
        .HREADY(HREADY), .HRESP(HRESP), .HRDATA(HRDATA),
        .HSEL_SRAM(HSEL_SRAM), .HREADYOUT_SRAM(HREADYOUT_SRAM),
        .HRESP_SRAM(HRESP_SRAM), .HRDATA_SRAM(HRDATA_SRAM),
        .HSEL_GPIO(HSEL_GPIO), .HREADYOUT_GPIO(HREADYOUT_GPIO),
        .HRESP_GPIO(HRESP_GPIO), .HRDATA_GPIO(HRDATA_GPIO),
        .HSEL_TIMER(HSEL_TIMER), .HREADYOUT_TIMER(HREADYOUT_TIMER),
        .HRESP_TIMER(HRESP_TIMER), .HRDATA_TIMER(HRDATA_TIMER),
        .HSEL_UART(HSEL_UART), .HREADYOUT_UART(HREADYOUT_UART),
        .HRESP_UART(HRESP_UART), .HRDATA_UART(HRDATA_UART)
    );
endmodule
`default_nettype wire
