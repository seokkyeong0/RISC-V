`timescale 1ns / 1ps
// 최상위 테스트벤치: 두 구성을 함께 돌리고 PASS/FAIL 을 출력한다.
module tb_ahb_lite;
    logic HCLK = 0;
    logic d0, d1;
    int   e0, e1;
    always #5 HCLK = ~HCLK;      // 100 MHz (가정)

    bus_test #(.PIPE(0)) u_cpu  (.HCLK, .done(d0), .errors(e0));
    bus_test #(.PIPE(1)) u_pipe (.HCLK, .done(d1), .errors(e1));

    initial begin
        wait (d0 === 1'b1 && d1 === 1'b1);
        if (e0 + e1 == 0) $display("RESULT: PASS");
        else              $display("RESULT: FAIL (%0d errors)", e0 + e1);
        $finish;
    end
    initial begin #50ms; $display("RESULT: FAIL (global timeout)"); $finish; end
endmodule
