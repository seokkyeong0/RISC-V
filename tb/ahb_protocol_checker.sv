`timescale 1ns / 1ps
// AHB-Lite 프로토콜 검사기 (매 클럭 에지에서 직전 사이클과 비교)
module ahb_protocol_checker (
    input  logic        HCLK, HRESETn,
    input  logic [31:0] HADDR,
    input  logic [1:0]  HTRANS,
    input  logic        HWRITE,
    input  logic [2:0]  HSIZE, HBURST,
    input  logic [31:0] HWDATA,
    input  logic        HREADY, HRESP,
    input  logic [3:0]  hsel,
    output int          errors
);
    logic        p_vld, p_ready, p_resp, p_wr, dph, dph_wr;
    logic [1:0]  p_trans;
    logic [31:0] p_addr, p_wdata;
    logic [2:0]  p_size;

    task automatic chk(input logic ok, input string msg);
        if (ok !== 1'b1) begin
            errors = errors + 1;
            if (errors <= 10) $display("[%0t] %m: PROTOCOL %s", $time, msg);
        end
    endtask

    initial errors = 0;

    always @(posedge HCLK) begin
        if (!HRESETn) begin
            p_vld <= 0; dph <= 0; dph_wr <= 0;
        end else begin
            chk((^{HTRANS, HREADY, HRESP}) !== 1'bx, "X on control");
            chk(HTRANS == 2'b00 || HTRANS == 2'b10, "HTRANS not IDLE/NONSEQ");
            chk(HBURST == 3'b000, "HBURST not SINGLE");
            chk((hsel & (hsel - 4'd1)) == 0, "HSEL not one-hot");
            if (HTRANS == 2'b10)
                chk((HSIZE == 0) || (HSIZE == 1 && !HADDR[0]) || (HSIZE == 2 && HADDR[1:0] == 0),
                    "unaligned or oversized transfer");
            if (!dph) chk(HREADY && !HRESP, "IDLE not answered with zero-wait OKAY");
            if (p_vld && !p_ready) begin
                if (p_resp) begin
                    chk(HRESP && HREADY, "ERROR 2nd cycle missing");
                    chk(HTRANS == 2'b00, "transfer not cancelled in ERROR 2nd cycle");
                end else if (p_trans == 2'b10)
                    chk(HTRANS == p_trans && HADDR == p_addr && HWRITE == p_wr && HSIZE == p_size,
                        "address phase changed during wait");
                if (dph_wr) chk(HWDATA == p_wdata, "HWDATA changed during wait");
            end
            if (HRESP && HREADY) chk(p_vld && p_resp && !p_ready, "single-cycle ERROR");
            if (HREADY) begin
                dph    <= HTRANS[1];
                dph_wr <= HTRANS[1] && HWRITE;
            end
            p_vld <= 1; p_ready <= HREADY; p_resp <= HRESP; p_trans <= HTRANS;
            p_addr <= HADDR; p_wr <= HWRITE; p_size <= HSIZE; p_wdata <= HWDATA;
        end
    end
endmodule
