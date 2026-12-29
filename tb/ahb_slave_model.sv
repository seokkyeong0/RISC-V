`timescale 1ns / 1ps
// 검증용 AHB-Lite 슬레이브 모델. 합성 대상이 아니다.
//  - wait_rand=0: 모든 전송에 wait_num 개의 wait state, 1: 0~3개 임의
//  - 오프셋 0x800~0x80F 접근에는 2사이클 ERROR (쓰기는 버린다)
//  - 응답할 읽기 데이터가 없는 사이클에는 HRDATA 에 쓰레기 값을 낸다
module ahb_slave_model #(parameter int ID = 0) (
    input  logic        HCLK, HRESETn, HSEL,
    input  logic [31:0] HADDR,
    input  logic [1:0]  HTRANS,
    input  logic        HWRITE,
    input  logic [2:0]  HSIZE,
    input  logic [31:0] HWDATA,
    input  logic        HREADY,
    output logic        HREADYOUT, HRESP,
    output logic [31:0] HRDATA,
    input  logic        wait_rand,
    input  int          wait_num,
    output int          xfer_cnt
);
    logic [31:0] mem [0:4095];
    logic        act, wr, bad, bad2;
    logic [13:0] a;
    logic [2:0]  sz;
    int          cnt;
    logic [3:0]  be;

    initial for (int i = 0; i < 4096; i++) mem[i] = {4'hA, 4'(ID), 8'h5C, 16'(i)};

    assign be = (sz == 3'd0) ? 4'b0001 << a[1:0] :
                (sz == 3'd1) ? 4'b0011 << {a[1], 1'b0} : 4'b1111;
    assign HREADYOUT = !act || (cnt == 0 && (!bad || bad2));
    assign HRESP     = act && cnt == 0 && bad;
    assign HRDATA    = (act && HREADYOUT && !wr && !bad) ? mem[a[13:2]] : {16'hDEAD, 16'(ID)};

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            act <= 0; wr <= 0; bad <= 0; bad2 <= 0; a <= 0; sz <= 0; cnt <= 0; xfer_cnt <= 0;
        end else begin
            if (act && !HREADYOUT) begin
                if (cnt != 0) cnt <= cnt - 1;
                else          bad2 <= 1;
            end
            if (act && HREADYOUT && wr && !bad)
                for (int b = 0; b < 4; b++)
                    if (be[b]) mem[a[13:2]][8*b +: 8] <= HWDATA[8*b +: 8];
            if (HREADY) begin
                act <= HSEL && HTRANS[1];
                if (HSEL && HTRANS[1]) begin
                    a <= HADDR[13:0]; wr <= HWRITE; sz <= HSIZE;
                    bad <= (HADDR[11:4] == 8'h80); bad2 <= 0;
                    cnt <= wait_rand ? int'($urandom & 32'd3) : wait_num;
                    xfer_cnt <= xfer_cnt + 1;
                end
            end
        end
    end
endmodule
