`timescale 1ns / 1ps
`default_nettype none
//-----------------------------------------------------------------------------
// ahb_dmem_adapter : CPU 데이터 포트(완료형 ready) -> ahb_master_bridge 요청 포트
//
//  CPU는 dmem_req && dmem_ready 인 클럭 에지까지 요청을 유지하고, 그 사이클의
//  rdata/err 를 사용한다. 요청은 버스에 한 번만 나가며 접근당 최소 2사이클이다.
//-----------------------------------------------------------------------------
module ahb_dmem_adapter (
    input  wire        HCLK,
    input  wire        HRESETn,
    input  wire        dmem_req,
    output wire        dmem_ready,
    output wire        dmem_err,
    output wire [31:0] dmem_rdata,
    output wire        req_valid,
    input  wire        req_ready,
    input  wire        rsp_valid,
    input  wire        rsp_err,
    input  wire [31:0] rsp_rdata
);
    reg busy;        // 요청이 수락되어 응답을 기다리는 중

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)                    busy <= 1'b0;
        else if (req_valid & req_ready)  busy <= 1'b1;
        else if (rsp_valid)              busy <= 1'b0;
    end

    assign req_valid  = dmem_req & ~busy;
    assign dmem_ready = rsp_valid;
    assign dmem_err   = rsp_err;
    assign dmem_rdata = rsp_rdata;
endmodule
`default_nettype wire
