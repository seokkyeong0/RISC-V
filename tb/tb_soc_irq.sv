// Whole SoC on the board top running sw/irq_demo.hex (sw/irq_demo.c): timer and
// UART interrupts, ECALL and a masked phase, seen from the board pins.
`timescale 1ns / 1ps
module tb_soc_irq;
    localparam real BIT_NS = 1.0e9 / 115200.0;
    logic sysclk = 0;
    always #4 sysclk = ~sysclk;                 // 125 MHz

    logic [3:0] sw = 4'b1000, btn = 4'b0000;    // sw[3] = 1 ms per LED step
    logic       rxd = 1'b1;
    wire  [3:0] led;
    wire        led6_r, txd, eth_rst_b;

`ifndef IRQ_HEX
 `define IRQ_HEX "sw/irq_demo.hex"
`endif
    zybo_z7_top #(.IMEM_INIT(`IRQ_HEX)) dut (.sysclk, .sw, .btn, .led, .led6_r,
        .uart_txd(txd), .uart_rxd(rxd), .eth_rst_b);

    int checks = 0, errors = 0;
    task automatic check(string what, logic ok);
        checks++;
        if (ok !== 1'b1) begin errors++; $display("ERROR %s at %0t", what, $realtime); end
    endtask

    byte unsigned rx_log [0:255];
    int rx_n = 0;
    initial forever begin
        logic [7:0] b;
        @(negedge txd);
        #(BIT_NS / 2);
        for (int i = 0; i < 8; i++) begin #(BIT_NS); b[i] = txd; end
        #(BIT_NS);
        check("UART stop bit", txd === 1'b1);
        rx_log[rx_n] = b; rx_n++;
    end
    task automatic send(logic [7:0] b);
        rxd = 0; #(BIT_NS);
        for (int i = 0; i < 8; i++) begin rxd = b[i]; #(BIT_NS); end
        rxd = 1; #(BIT_NS);
    endtask
    task automatic wait_rx(int n, real timeout_ns);
        for (real t = 0; t < timeout_ns && rx_n < n; t += 1000.0) #1000;
        check("UART byte count", rx_n == n);
    endtask

    // Interrupt requests and the traps the core took for them
    wire clk = dut.clk;
    int  n_timer = 0, n_uart = 0, n_ecall = 0, n_other = 0;
    always @(posedge clk) if (dut.rst_n) begin
        if (dut.u_soc.u_core.u_csr.trap_valid) begin
            if (!dut.u_soc.u_core.u_csr.trap_is_irq)
                if (dut.u_soc.u_core.ex_is_ecall) n_ecall++; else n_other++;
            else if (dut.u_soc.uart_irq) n_uart++;
            else n_timer++;
        end
    end

    realtime t_led;  logic [3:0] led0;  int n0;
    initial begin
        wait_rx(5, 2.0e6);
        check("banner", rx_log[0] === "I" && rx_log[1] === "R" && rx_log[2] === "Q" &&
                        rx_log[3] === 8'h0D && rx_log[4] === 8'h0A);
        // Timer interrupt: exact period, whatever main() is doing
        @(led); @(led) t_led = $realtime; led0 = led;
        @(led);
        check("LED step is 1 ms", $realtime - t_led > 0.999e6 && $realtime - t_led < 1.001e6);
        check("LED counts up", led === led0 + 4'd1);

        // UART interrupt: echo
        send(8'h41); send(8'h00); send(8'hFF); send(8'h5A);
        wait_rx(9, 1.0e6);
        check("echo", rx_log[5] === 8'h41 && rx_log[6] === 8'h00 &&
                      rx_log[7] === 8'hFF && rx_log[8] === 8'h5A);
        check("no ECALL yet", n_ecall == 0);

        // ECALL once per press
        btn[1] = 1; #17.0e6 btn[1] = 0;
        check("one ECALL", n_ecall == 1 && rx_n == 10 && rx_log[9] === "E");

        // Interrupts off while btn[2] is held: nothing moves, nothing is lost
        btn[2] = 1; #20000 led0 = led;  n0 = n_timer + n_uart;
        send("x"); send("y");
        #2.5e6;
        check("LEDs frozen", led === led0);
        check("no echo while masked", rx_n == 10);
        check("no interrupt while masked", n_timer + n_uart == n0);
        btn[2] = 0;
        wait_rx(12, 1.0e6);
        check("held characters", rx_log[10] === "x" && rx_log[11] === "y");
        led0 = led; #1.1e6 check("LEDs run again", led !== led0);

        check("never halts", dut.halted === 1'b0);
        check("no other trap", n_other == 0);
        check("UART interrupts", n_uart >= 5 && n_uart <= 6);
        $display("timer %0d, uart %0d, ecall %0d", n_timer, n_uart, n_ecall);
        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #60.0e6; $display("RESULT: FAIL (timeout)"); $finish; end
endmodule
