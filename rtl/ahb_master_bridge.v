`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_master_bridge : 요청/응답 분리형 포트 -> AHB-Lite 마스터
//
//  - 수락 : req_valid && req_ready 인 클럭 에지. 수락 전까지 요청 신호를 유지해야 한다.
//           (예외: 에러 응답 사이클에는 요청을 취소하거나 바꿀 수 있다)
//  - 응답 : 수락한 요청마다 rsp_valid 가 순서대로 1사이클. 응답 사이클에 다음
//           요청을 수락할 수 있어 wait가 없으면 사이클당 1전송.
//  - 에러 : 에러 응답 사이클에는 다음 주소 페이즈를 IDLE로 취소한다.
//  - 비정렬/잘못된 size 요청은 버스에 내보내지 않고 에러로 응답한다.
//-----------------------------------------------------------------------------
module ahb_master_bridge (
    input  wire        HCLK,
    input  wire        HRESETn,
    // 요청
    input  wire        req_valid,
    input  wire        req_we,
    input  wire [1:0]  req_size,     // 00 byte, 01 halfword, 10 word
    input  wire [31:0] req_addr,
    input  wire [31:0] req_wdata,    // 바이트 레인 정렬
    output wire        req_ready,
    // 응답
    output wire        rsp_valid,
    output wire [31:0] rsp_rdata,    // 워드 전체
    output wire        rsp_err,
    // AHB-Lite 마스터
    output wire [31:0] HADDR,
    output wire [1:0]  HTRANS,
    output wire        HWRITE,
    output wire [2:0]  HSIZE,
    output wire [2:0]  HBURST,
    output wire [3:0]  HPROT,
    output wire        HMASTLOCK,
    output reg  [31:0] HWDATA,
    input  wire [31:0] HRDATA,
    input  wire        HREADY,
    input  wire        HRESP
);
    localparam [1:0] TRN_IDLE = 2'b00, TRN_NONSEQ = 2'b10;

    reg dph_bus;     // 버스 전송이 데이터 페이즈에 있음
    reg dph_local;   // 버스에 내보내지 않은 비정렬 요청의 응답 차례
    reg err_2nd;     // ERROR 응답의 두 번째 사이클

    wire illegal = (req_size == 2'b11) ||
                   (req_size == 2'b01 && req_addr[0]) ||
                   (req_size == 2'b10 && req_addr[1:0] != 2'b00);
    wire cancel  = err_2nd | dph_local;
    wire accept  = req_valid & req_ready;

    assign req_ready = HREADY & ~cancel;

    assign HTRANS    = (req_valid & ~illegal & ~cancel) ? TRN_NONSEQ : TRN_IDLE;
    assign HADDR     = req_addr;
    assign HWRITE    = req_we;
    assign HSIZE     = {1'b0, req_size};
    assign HBURST    = 3'b000;       // SINGLE
    assign HPROT     = 4'b0011;      // data, privileged, non-bufferable, non-cacheable
    assign HMASTLOCK = 1'b0;

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            dph_bus   <= 1'b0;
            dph_local <= 1'b0;
            err_2nd   <= 1'b0;
            HWDATA    <= 32'b0;
        end else begin
            err_2nd <= dph_bus & HRESP & ~HREADY;
            if (HREADY) begin
                dph_bus   <= accept & ~illegal;
                dph_local <= accept &  illegal;
            end
            if (accept & req_we)
                HWDATA <= req_wdata;
        end
    end

    assign rsp_valid = HREADY & (dph_bus | dph_local);
    assign rsp_err   = rsp_valid & (dph_local | HRESP);
    assign rsp_rdata = HRDATA;
endmodule
`default_nettype wire
