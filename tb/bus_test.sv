`timescale 1ns / 1ps
// 셀프체크 시험 본체.
//  PIPE=0: ahb_lite_bus (CPU 데이터 포트, SoC 에서 쓰는 구성)
//  PIPE=1: ahb_master_bridge + ahb_lite_interconnect (파이프라인 요청 포트)
module bus_test #(parameter bit PIPE = 0, parameter int NRAND = 20000) (
    input  logic HCLK,
    output logic done,
    output int   errors
);
    localparam int MAXN = 32768;
    logic        rst_n;
    logic        req, we, ready, rvalid, err;
    logic [1:0]  size;
    logic [31:0] addr, wdata, rdata;

    logic [31:0] HADDR, HWDATA;
    logic [1:0]  HTRANS;
    logic        HWRITE, HREADY, HRESP, HMASTLOCK;
    logic [2:0]  HSIZE, HBURST;
    logic [3:0]  HPROT;
    logic [3:0]  hsel, hreadyout, hresp;
    logic [31:0] hrd [0:3];
    logic        wait_rand;
    int          wait_num, scnt [0:3], perr;

    `define SLV_PORTS \
        .HSEL_SRAM (hsel[0]), .HREADYOUT_SRAM (hreadyout[0]), .HRESP_SRAM (hresp[0]), .HRDATA_SRAM (hrd[0]), \
        .HSEL_GPIO (hsel[1]), .HREADYOUT_GPIO (hreadyout[1]), .HRESP_GPIO (hresp[1]), .HRDATA_GPIO (hrd[1]), \
        .HSEL_TIMER(hsel[2]), .HREADYOUT_TIMER(hreadyout[2]), .HRESP_TIMER(hresp[2]), .HRDATA_TIMER(hrd[2]), \
        .HSEL_UART (hsel[3]), .HREADYOUT_UART (hreadyout[3]), .HRESP_UART (hresp[3]), .HRDATA_UART (hrd[3])

    generate
        if (PIPE) begin : g_pipe
            logic [31:0] HRDATA;
            ahb_master_bridge u_bridge (
                .HCLK, .HRESETn(rst_n),
                .req_valid(req), .req_we(we), .req_size(size), .req_addr(addr), .req_wdata(wdata),
                .req_ready(ready), .rsp_valid(rvalid), .rsp_rdata(rdata), .rsp_err(err),
                .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK, .HWDATA,
                .HRDATA, .HREADY, .HRESP);
            ahb_lite_interconnect u_ic (
                .HCLK, .HRESETn(rst_n), .HADDR, .HTRANS, .HREADY, .HRESP, .HRDATA, `SLV_PORTS);
        end else begin : g_cpu
            ahb_lite_bus u_bus (
                .HCLK, .HRESETn(rst_n),
                .dmem_req(req), .dmem_we(we), .dmem_size(size), .dmem_addr(addr), .dmem_wdata(wdata),
                .dmem_rdata(rdata), .dmem_ready(ready), .dmem_err(err),
                .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HPROT, .HMASTLOCK, .HWDATA, .HREADY,
                `SLV_PORTS);
            assign rvalid = ready;
            assign HRESP  = u_bus.HRESP;
        end
        for (genvar g = 0; g < 4; g++) begin : g_slv
            ahb_slave_model #(.ID(g)) u_slv (
                .HCLK, .HRESETn(rst_n), .HSEL(hsel[g]), .HADDR, .HTRANS, .HWRITE, .HSIZE, .HWDATA,
                .HREADY, .HREADYOUT(hreadyout[g]), .HRESP(hresp[g]), .HRDATA(hrd[g]),
                .wait_rand, .wait_num, .xfer_cnt(scnt[g]));
        end
    endgenerate

    ahb_protocol_checker u_chk (
        .HCLK, .HRESETn(rst_n), .HADDR, .HTRANS, .HWRITE, .HSIZE, .HBURST, .HWDATA,
        .HREADY, .HRESP, .hsel, .errors(perr));

    // ---- 기준 모델 ----
    logic [31:0] ref_mem [0:16383];              // {slave[1:0], word[11:0]}
    int          exp_cnt [0:3];
    logic        q_vld, q_rd, q_err;             // 응답 대기 중인 요청의 기대값
    logic [31:0] q_data, q_addr;
    logic [3:0]  q_be;
    int          tb_err, n_chk, c_unm, c_mis, c_slverr, c_rdok, c_wrok, c_b2b;

    // ---- 자극 ----
    logic [31:0] s_addr [0:MAXN-1], s_wdata [0:MAXN-1];
    logic [1:0]  s_size [0:MAXN-1];
    logic        s_we   [0:MAXN-1];
    int          ns, cycles;

    task automatic fail(input string msg);
        tb_err = tb_err + 1;
        if (tb_err <= 10) $display("[%0t] PIPE=%0d FAIL %s", $time, PIPE, msg);
    endtask

    // 메모리 맵을 RTL 과 별개로 기술: 0~3 슬레이브, -1 미할당
    function automatic int region(input logic [31:0] x);
        if (x >= 32'h2000_0000 && x <= 32'h2000_3FFF) return 0;
        if (x >= 32'h4000_0000 && x <= 32'h4000_0FFF) return 1;
        if (x >= 32'h4000_1000 && x <= 32'h4000_1FFF) return 2;
        if (x >= 32'h4000_2000 && x <= 32'h4000_2FFF) return 3;
        return -1;
    endfunction

    task automatic predict();
        int r; logic mis; int idx;
        r   = region(addr);
        mis = (size == 3) || (size == 1 && addr[0]) || (size == 2 && addr[1:0] != 0);
        q_vld = 1; q_rd = !we; q_err = 0; q_addr = addr; q_data = 0;
        q_be = (size == 0) ? 4'b0001 << addr[1:0] : (size == 1) ? 4'b0011 << addr[1:0] : 4'hF;
        if (mis)        begin q_err = 1; c_mis++; end
        else if (r < 0) begin q_err = 1; c_unm++; end
        else begin
            exp_cnt[r] = exp_cnt[r] + 1;
            if (addr[11:4] == 8'h80) begin q_err = 1; c_slverr++; end
            else begin
                idx = {18'b0, r[1:0], addr[13:2]};
                q_data = ref_mem[idx];
                if (we) begin
                    for (int b = 0; b < 4; b++) if (q_be[b]) ref_mem[idx][8*b +: 8] = wdata[8*b +: 8];
                    c_wrok++;
                end else c_rdok++;
            end
        end
    endtask

    task automatic check_rsp();
        logic [31:0] m;
        m = {{8{q_be[3]}}, {8{q_be[2]}}, {8{q_be[1]}}, {8{q_be[0]}}};
        n_chk++;
        if (!q_vld) fail("unexpected response");
        else begin
            if (err !== q_err) fail($sformatf("addr %h err=%b expected %b", q_addr, err, q_err));
            if (q_rd && !q_err && ((rdata & m) !== (q_data & m)))
                fail($sformatf("addr %h rdata=%h expected %h mask %h", q_addr, rdata, q_data, m));
        end
        q_vld = 0;
    endtask

    // 한 클럭 에지에서 응답과 수락을 처리한다. acc=1 이면 현재 요청이 끝났다.
    task automatic sample(output logic acc);
        acc = req && ready;
        if (PIPE) begin
            if (rvalid && acc) c_b2b++;
            if (rvalid && err && acc) fail("request accepted during error response");
            if (rvalid) check_rsp();
            if (acc) predict();
        end else if (ready) begin
            if (!req) fail("dmem_ready without dmem_req");
            else begin predict(); check_rsp(); end
        end
    endtask

    task automatic add(input logic w, input logic [1:0] sz, input logic [31:0] a, input logic [31:0] d);
        s_we[ns] = w; s_size[ns] = sz; s_addr[ns] = a; s_wdata[ns] = d; ns++;
    endtask

    // 자극 ns 개를 실행한다. idle_pct: 요청 사이에 빈 사이클을 넣을 확률
    task automatic run(input string name, input int idle_pct);
        int i, t, first, last, chk0; logic acc, have, tmo;
        i = 0; t = 0; first = -1; last = 0; have = 0; chk0 = n_chk;
        tmo = 0;
        while (!tmo && (i < ns || have || q_vld)) begin
            @(posedge HCLK);
            t++;
            if (req && first < 0) first = t;
            sample(acc);
            if (rvalid) last = t;
            if (acc) have = 0;
            #1;   // 샘플링 후 1 ns 뒤에 구동해 시뮬레이터 간 경쟁을 없앤다
            if (!have) begin
                if (i < ns && (int'($urandom % 100) >= idle_pct)) begin
                    req = 1; we = s_we[i]; size = s_size[i]; addr = s_addr[i]; wdata = s_wdata[i];
                    i++; have = 1;
                end else begin
                    req = 0; addr = $urandom; wdata = $urandom; we = 1'($urandom); size = 2'($urandom);
                end
            end
            if (t > 20*ns + 100) begin fail({"timeout in ", name}); tmo = 1; end
        end
        cycles = last - first + 1;
        if (n_chk - chk0 != ns) fail($sformatf("%s: %0d responses, expected %0d", name, n_chk - chk0, ns));
        repeat (3) begin @(posedge HCLK); sample(acc); end
        for (int k = 0; k < 4; k++)
            if (scnt[k] != exp_cnt[k])
                fail($sformatf("%s: slave %0d got %0d transfers, expected %0d", name, k, scnt[k], exp_cnt[k]));
        $display("PIPE=%0d %-28s %6d transfers %7d cycles  %s", PIPE, name, ns, cycles,
                 (tb_err == 0 && perr == 0) ? "ok" : "FAIL");
        ns = 0;
    endtask

    task automatic expect_cycles(input int want);
        if (cycles != want) fail($sformatf("took %0d cycles, expected %0d", cycles, want));
    endtask

    task automatic reset_dut();
        rst_n = 0; req = 0; we = 0; size = 0; addr = 0; wdata = 0; q_vld = 0;
        for (int k = 0; k < 4; k++) exp_cnt[k] = 0;
        repeat (3) @(negedge HCLK);
        rst_n = 1;
    endtask

    logic [31:0] base [0:3];
    logic [31:0] ra; int rr, n0;
    logic a0;

    initial begin
        done = 0; tb_err = 0; n_chk = 0; ns = 0; wait_rand = 0; wait_num = 0;
        c_unm = 0; c_mis = 0; c_slverr = 0; c_rdok = 0; c_wrok = 0; c_b2b = 0;
        base[0] = 32'h2000_0000; base[1] = 32'h4000_0000; base[2] = 32'h4000_1000; base[3] = 32'h4000_2000;
        for (int s = 0; s < 4; s++) for (int i = 0; i < 4096; i++)
            ref_mem[s*4096 + i] = {4'hA, 4'(s), 8'h5C, 16'(i)};
        reset_dut();

        // 1. 주소 디코드 경계와 미할당 주소
        for (int s = 0; s < 4; s++) begin
            n0 = (s == 0) ? 32'h3FFC : 32'hFFC;
            for (int w = 1; w >= 0; w--) begin
                add(w[0], 2, base[s], 32'h1111_0000 + s);
                add(w[0], 2, base[s] + n0, 32'h2222_0000 + s);
            end
        end
        add(0, 2, 32'h0000_0000, 0); add(0, 2, 32'h1FFF_FFFC, 0); add(1, 2, 32'h2000_4000, 1);
        add(0, 2, 32'h3FFF_FFFC, 0); add(1, 2, 32'h4000_3000, 1); add(0, 0, 32'hFFFF_FFFF, 0);
        add(0, 2, 32'h6000_0000, 0); add(0, 2, 32'hC000_1000, 0); add(0, 2, 32'h4001_0000, 0);
        run("decode boundaries", 0);

        // 2. 바이트/하프워드: 모든 레인에 쓰고 모든 크기로 다시 읽기
        for (int s = 0; s < 4; s++) begin
            for (int b = 0; b < 4; b++) add(1, 0, base[s] + 32'h20 + b, 32'hC3B2_A190 ^ (32'h0101_0101 * s));
            for (int h = 0; h < 4; h += 2) add(1, 1, base[s] + 32'h24 + h, 32'h8877_6655 + s);
            add(1, 0, base[s] + 32'h29, 32'hFFFF_FFFF);
            for (int w = 0; w < 12; w += 4) add(0, 2, base[s] + 32'h20 + w, 0);
            for (int b = 0; b < 4; b++) add(0, 0, base[s] + 32'h20 + b, 0);
            for (int h = 0; h < 4; h += 2) add(0, 1, base[s] + 32'h24 + h, 0);
        end
        run("byte/halfword lanes", 0);

        // 3. 매번 슬레이브를 바꾸는 연속 전송, wait 0~3. 사이클 수까지 확인
        for (int w = 0; w < 4; w++) begin
            wait_num = w;
            for (int i = 0; i < 64; i++) add(~i[2], 2, base[i & 3] + 32'h100 + 4*(i >> 3), $urandom);
            run($sformatf("back-to-back, wait=%0d", w), 0);
            expect_cycles(PIPE ? 64*(1 + w) + 1 : 64*(2 + w));
        end
        wait_num = 0;

        // 4. ERROR: default slave, 슬레이브 ERROR, 비정렬. 에러 바로 뒤의 정상 전송 포함
        for (int w = 0; w < 3; w++) begin
            wait_num = w;
            for (int s = 0; s < 4; s++) begin
                add(1, 2, base[s] + 32'h40, 32'hCAFE_0000 + s);
                add(1, 2, 32'h5000_0000, 32'hBAD0_BAD0);
                add(0, 2, base[s] + 32'h40, 0);
                add(1, 2, base[s] + 32'h800, 32'hBAD1_BAD1);
                add(0, 2, base[s] + 32'h800, 0);
                add(1, 2, base[s] + 32'h41, 32'hBAD2_BAD2);
                add(1, 1, base[s] + 32'h43, 32'hBAD3_BAD3);
                add(1, 3, base[s] + 32'h40, 32'hBAD4_BAD4);
                add(0, 2, base[s] + 32'h40, 0);
            end
            run($sformatf("error responses, wait=%0d", w), 0);
        end
        wait_num = 0;

        // 5. 에러 응답을 본 마스터가 다음 요청을 취소 (파이프라인 포트만)
        if (PIPE) begin
            @(posedge HCLK); sample(a0); #1;
            req = 1; we = 0; size = 2; addr = 32'h5000_0000;
            @(posedge HCLK); sample(a0); if (!a0) fail("cancel: 1st not accepted");
            #1; we = 1; addr = base[0] + 32'h44; wdata = 32'hDEAD_0001;
            @(posedge HCLK); sample(a0); if (a0) fail("cancel: accepted in ERROR 1st cycle");
            @(posedge HCLK); if (!(rvalid && err)) fail("cancel: no error response");
            sample(a0); if (a0) fail("cancel: accepted in ERROR 2nd cycle");
            #1; req = 0;
            add(0, 2, base[0] + 32'h44, 0);
            run("cancel after error", 0);
        end

        // 6. wait state 도중 리셋
        wait_num = 3;
        @(posedge HCLK); #1; req = 1; we = 0; size = 2; addr = base[1] + 32'h40;
        repeat (2) @(posedge HCLK);
        #1; if (HREADY !== 0) fail("reset test: not in wait state");
        reset_dut();
        if (HREADY !== 1 || HTRANS !== 0) fail("bus not idle after reset");
        wait_num = 0;
        add(0, 2, base[1] + 32'h40, 0); add(0, 2, base[3] + 32'h40, 0);
        run("reset during wait", 0);

        // 7. 임의 전송 (임의 wait, 임의 유휴 간격)
        wait_rand = 1;
        for (int p = 0; p < 2; p++) begin
            for (int i = 0; i < NRAND; i++) begin
                rr = int'($urandom % 100);
                ra = base[$urandom & 3] + ($urandom & 32'h3F);
                if (rr < 5)       ra = ra | 32'h800;
                else if (rr < 10) ra = $urandom;
                size = 2'($urandom % 3);
                if (rr >= 15) ra = ra & ~((32'd1 << size) - 1);
                add(1'($urandom), size, ra, $urandom);
            end
            run(p == 0 ? "random, no idle" : "random, 40% idle", p == 0 ? 0 : 40);
        end

        if (c_unm == 0 || c_mis == 0 || c_slverr == 0 || c_rdok == 0 || c_wrok == 0 || (PIPE && c_b2b == 0))
            fail("scenario not covered");
        $display("PIPE=%0d checked %0d responses: read %0d, write %0d, unmapped %0d, misaligned %0d, slave error %0d, overlapped %0d",
                 PIPE, n_chk, c_rdok, c_wrok, c_unm, c_mis, c_slverr, c_b2b);
        errors = tb_err + perr;
        done = 1;
    end
endmodule
