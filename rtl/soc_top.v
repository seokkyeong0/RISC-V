`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// soc_top : 보드와 무관한 SoC 최상위
//   rv32i_core + imem + ahb_lite_bus + SRAM / GPIO / Timer / UART
//  - clk 는 CLK_HZ 의 단일 클럭, rst_n 은 비동기 assert / 동기 deassert.
//    클럭 생성과 리셋 동기화는 보드 최상위(zybo_z7_top)가 맡는다.
//  - 인터럽트: timer_irq -> 코어의 timer 인터럽트(mcause 7),
//    uart_irq -> external 인터럽트(mcause 11). 관찰용으로 밖에도 내보낸다.
//-----------------------------------------------------------------------------
module soc_top #(
    parameter         CLK_HZ     = 100_000_000,
    parameter         BAUD       = 115_200,
    parameter         IMEM_AW    = 12,               // 워드 주소 비트, 12 = 16 KB
    parameter         IMEM_INIT  = "imem_init.hex",
    parameter integer SRAM_AW    = 14,               // log2(바이트), 14 = 16 KB
    parameter integer GPIO_WIDTH = 16
) (
    input  wire                  clk,
    input  wire                  rst_n,

    input  wire [GPIO_WIDTH-1:0] gpio_i,
    output wire [GPIO_WIDTH-1:0] gpio_o,
    output wire [GPIO_WIDTH-1:0] gpio_oe,

    input  wire                  uart_rxd,
    output wire                  uart_txd,

    output wire                  timer_irq,
    output wire                  uart_irq,

    output wire                  halted,             // 핸들러 없이(mtvec = 0) 트랩이 나서 코어 정지
    output wire [3:0]            trap_cause,
    output wire [31:0]           trap_pc
);
    wire        imem_en;
    wire [31:0] imem_addr, imem_rdata;
    wire        dmem_req, dmem_we, dmem_ready, dmem_err;
    wire [1:0]  dmem_size;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;

    wire [31:0] haddr, hwdata;
    wire [1:0]  htrans;
    wire [2:0]  hsize;
    wire        hwrite, hready;
    wire        hsel_sram,  hreadyout_sram,  hresp_sram;
    wire        hsel_gpio,  hreadyout_gpio,  hresp_gpio;
    wire        hsel_timer, hreadyout_timer, hresp_timer;
    wire        hsel_uart,  hreadyout_uart,  hresp_uart;
    wire [31:0] hrdata_sram, hrdata_gpio, hrdata_timer, hrdata_uart;

    rv32i_core #(.RESET_PC(32'h0000_0000)) u_core (
        .clk(clk), .rst_n(rst_n),
        .imem_en(imem_en), .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_req(dmem_req), .dmem_we(dmem_we), .dmem_size(dmem_size),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready), .dmem_err(dmem_err),
        .irq_timer(timer_irq), .irq_external(uart_irq),
        .halted(halted), .trap_cause(trap_cause), .trap_pc(trap_pc)
    );

    imem #(.ADDR_WIDTH(IMEM_AW), .INIT_FILE(IMEM_INIT)) u_imem (
        .clk(clk), .imem_en(imem_en), .imem_addr(imem_addr), .imem_rdata(imem_rdata)
    );

    ahb_lite_bus #(.SRAM_AW(SRAM_AW)) u_bus (
        .HCLK(clk), .HRESETn(rst_n),
        .dmem_req(dmem_req), .dmem_we(dmem_we), .dmem_size(dmem_size),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready), .dmem_err(dmem_err),
        .HADDR(haddr), .HTRANS(htrans), .HWRITE(hwrite), .HSIZE(hsize),
        .HBURST(), .HPROT(), .HMASTLOCK(), .HWDATA(hwdata), .HREADY(hready),
        .HSEL_SRAM(hsel_sram),   .HREADYOUT_SRAM(hreadyout_sram),
        .HRESP_SRAM(hresp_sram), .HRDATA_SRAM(hrdata_sram),
        .HSEL_GPIO(hsel_gpio),   .HREADYOUT_GPIO(hreadyout_gpio),
        .HRESP_GPIO(hresp_gpio), .HRDATA_GPIO(hrdata_gpio),
        .HSEL_TIMER(hsel_timer),   .HREADYOUT_TIMER(hreadyout_timer),
        .HRESP_TIMER(hresp_timer), .HRDATA_TIMER(hrdata_timer),
        .HSEL_UART(hsel_uart),   .HREADYOUT_UART(hreadyout_uart),
        .HRESP_UART(hresp_uart), .HRDATA_UART(hrdata_uart)
    );

    ahb_sram #(.ADDR_W(SRAM_AW)) u_sram (
        .HCLK(clk), .HRESETn(rst_n), .HSEL(hsel_sram), .HADDR(haddr),
        .HTRANS(htrans), .HWRITE(hwrite), .HSIZE(hsize), .HWDATA(hwdata),
        .HREADY(hready), .HREADYOUT(hreadyout_sram), .HRDATA(hrdata_sram),
        .HRESP(hresp_sram)
    );

    ahb_gpio #(.WIDTH(GPIO_WIDTH)) u_gpio (
        .HCLK(clk), .HRESETn(rst_n), .HSEL(hsel_gpio), .HADDR(haddr),
        .HTRANS(htrans), .HWRITE(hwrite), .HSIZE(hsize), .HWDATA(hwdata),
        .HREADY(hready), .HREADYOUT(hreadyout_gpio), .HRDATA(hrdata_gpio),
        .HRESP(hresp_gpio),
        .gpio_i(gpio_i), .gpio_o(gpio_o), .gpio_oe(gpio_oe)
    );

    ahb_timer u_timer (
        .HCLK(clk), .HRESETn(rst_n), .HSEL(hsel_timer), .HADDR(haddr),
        .HTRANS(htrans), .HWRITE(hwrite), .HSIZE(hsize), .HWDATA(hwdata),
        .HREADY(hready), .HREADYOUT(hreadyout_timer), .HRDATA(hrdata_timer),
        .HRESP(hresp_timer),
        .irq(timer_irq)
    );

    ahb_uart #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_uart (
        .HCLK(clk), .HRESETn(rst_n), .HSEL(hsel_uart), .HADDR(haddr),
        .HTRANS(htrans), .HWRITE(hwrite), .HSIZE(hsize), .HWDATA(hwdata),
        .HREADY(hready), .HREADYOUT(hreadyout_uart), .HRDATA(hrdata_uart),
        .HRESP(hresp_uart),
        .uart_rxd(uart_rxd), .uart_txd(uart_txd), .irq(uart_irq)
    );
endmodule
`default_nettype wire
