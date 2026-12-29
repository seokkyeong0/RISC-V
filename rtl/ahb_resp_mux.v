`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_resp_mux : 응답 mux
//  HREADY=1 에서 HSEL 을 래치해 데이터 페이즈의 슬레이브를 선택한다.
//  인덱스: [0] SRAM, [1] GPIO, [2] Timer, [3] UART, [4] default slave
//-----------------------------------------------------------------------------
module ahb_resp_mux (
    input  wire        HCLK,
    input  wire        HRESETn,
    input  wire [4:0]  hsel,             // 주소 페이즈, one-hot
    input  wire [4:0]  hreadyout,
    input  wire [4:0]  hresp,
    input  wire [31:0] hrdata_sram,
    input  wire [31:0] hrdata_gpio,
    input  wire [31:0] hrdata_timer,
    input  wire [31:0] hrdata_uart,
    output wire        HREADY,
    output wire        HRESP,
    output wire [31:0] HRDATA
);
    reg [4:0] dsel;                      // 데이터 페이즈, one-hot (리셋 후 0)

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)    dsel <= 5'b0;
        else if (HREADY) dsel <= hsel;
    end

    assign HREADY = &(hreadyout | ~dsel);   // 선택된 슬레이브가 없으면 1
    assign HRESP  = |(hresp & dsel);
    assign HRDATA = ({32{dsel[0]}} & hrdata_sram)  |
                    ({32{dsel[1]}} & hrdata_gpio)  |
                    ({32{dsel[2]}} & hrdata_timer) |
                    ({32{dsel[3]}} & hrdata_uart);  // default slave 는 0
endmodule
`default_nettype wire
