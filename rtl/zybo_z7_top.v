`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// zybo_z7_top : Zybo Z7-20 보드 최상위 (핀은 constraints/zybo_z7_20.xdc)
//  - sysclk 125 MHz -> MMCM -> 100 MHz
//  - 리셋: btn[0] 을 누르거나 MMCM 이 lock 되지 않은 동안
//  - GPIO 배치: [3:0] LED(출력), [7:4] 스위치, [10:8] 버튼 1~3, 나머지 0
//-----------------------------------------------------------------------------
module zybo_z7_top #(
    parameter IMEM_INIT = "imem_init.hex"
) (
    input  wire       sysclk,
    input  wire [3:0] sw,
    input  wire [3:0] btn,          // 누르면 1
    output wire [3:0] led,
    output wire       led6_r,       // 코어가 트랩으로 정지하면 켜짐
    output wire       uart_txd,     // Pmod JE2
    input  wire       uart_rxd,     // Pmod JE3
    output wire       eth_rst_b
);
    // sysclk 는 이더넷 PHY 가 만든다. PHY 가 리셋되면 클럭도 멈추므로 1 로 고정.
    assign eth_rst_b = 1'b1;

    // 125 MHz x 8 = VCO 1000 MHz, / 10 = 100 MHz
    wire clk_mmcm, clk, clkfb, locked;
    MMCME2_BASE #(
        .CLKIN1_PERIOD   (8.000),
        .DIVCLK_DIVIDE   (1),
        .CLKFBOUT_MULT_F (8.000),
        .CLKOUT0_DIVIDE_F(10.000)
    ) u_mmcm (
        .CLKIN1(sysclk), .CLKFBIN(clkfb), .CLKFBOUT(clkfb),
        .CLKOUT0(clk_mmcm), .LOCKED(locked),
        .RST(1'b0), .PWRDWN(1'b0),
        .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(),
        .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
    );
    BUFG u_bufg (.I(clk_mmcm), .O(clk));

    // 비동기 assert, 동기 deassert
    wire rst_async_n = locked & ~btn[0];
    (* ASYNC_REG = "TRUE" *) reg [2:0] rst_sync = 3'b000;
    always @(posedge clk or negedge rst_async_n)
        if (!rst_async_n) rst_sync <= 3'b000;
        else              rst_sync <= {rst_sync[1:0], 1'b1};
    wire rst_n = rst_sync[2];

    // RGB LED 를 계속 1 로 두면 너무 밝으므로 (Digilent 매뉴얼) 듀티 1/8 로 켠다
    wire       halted;
    reg  [9:0] pwm = 10'd0;
    always @(posedge clk) pwm <= pwm + 10'd1;
    assign led6_r = halted & (pwm[9:7] == 3'd0);

    wire [15:0] gpio_o, gpio_oe;
    assign led = gpio_o[3:0] & gpio_oe[3:0];

    soc_top #(.CLK_HZ(100_000_000), .IMEM_INIT(IMEM_INIT)) u_soc (
        .clk(clk), .rst_n(rst_n),
        .gpio_i({5'b0, btn[3:1], sw, led}), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
        .uart_rxd(uart_rxd), .uart_txd(uart_txd),
        .timer_irq(), .uart_irq(),
        .halted(halted), .trap_cause(), .trap_pc()
    );
endmodule
`default_nettype wire
