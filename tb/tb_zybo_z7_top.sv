// Whole SoC on the board top: runs sw/imem_init.hex (sw/soc_demo.c) and looks
// only at board pins, in real time. A second instance runs tb/soc_fault.hex
// (load from an unmapped address) to check the path from bus error to LED6.
`timescale 1ns / 1ps
module tb_zybo_z7_top;
    localparam real BIT_NS = 1.0e9 / 115200.0;
    logic sysclk = 0;
    always #4 sysclk = ~sysclk;                 // 125 MHz

    logic [3:0] sw = 4'b1101, btn = 4'b0000;    // sw[3] = 1 ms per LED step
    logic       rxd = 1'b1;
    wire  [3:0] led, led_f;
    wire        led6_r, txd, eth_rst_b, fault_r, txd_f, eth_f;

`ifndef DEMO_HEX
 `define DEMO_HEX "sw/imem_init.hex"
 `define FAULT_HEX "tb/soc_fault.hex"
`endif
    zybo_z7_top #(.IMEM_INIT(`DEMO_HEX)) dut (.sysclk, .sw, .btn, .led, .led6_r,
        .uart_txd(txd), .uart_rxd(rxd), .eth_rst_b);
    zybo_z7_top #(.IMEM_INIT(`FAULT_HEX)) dut_fault (.sysclk, .sw(4'b0), .btn(4'b0), .led(led_f),
        .led6_r(fault_r), .uart_txd(txd_f), .uart_rxd(1'b1), .eth_rst_b(eth_f));

    int checks = 0, errors = 0;
    task automatic check(string what, logic ok);
        checks++;
        if (ok !== 1'b1) begin errors++; $display("ERROR %s at %0t", what, $realtime); end
    endtask

    // UART terminal: decodes the pin with its own bit time
    byte unsigned rx_log [0:255];
    int  rx_n = 0;
    logic rx_abort = 0;                         // set while the reset button cuts a frame
    initial forever begin
        logic [7:0] b;
        @(negedge txd);
        #(BIT_NS / 2);
        if (!rx_abort) begin
            check("UART start bit", txd === 1'b0);
            for (int i = 0; i < 8; i++) begin #(BIT_NS); b[i] = txd; end
            #(BIT_NS);
            check("UART stop bit", txd === 1'b1);
            rx_log[rx_n] = b; rx_n++;
        end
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

    // Fault instance: count LED6 activity, the core must never drive the other pins
    int fault_pulses = 0, halted_pulses = 0;
    always @(posedge fault_r) fault_pulses++;
    always @(posedge led6_r)  halted_pulses++;

    localparam int BANNER_N = 23;
    localparam logic [8*BANNER_N-1:0] BANNER = "RISC-V SoC\015\012SRAM OK\015\012  ";
    realtime t_led;  logic [3:0] led0;
    initial begin
        #2000;
        check("PHY reset released", eth_rst_b === 1'b1);
        check("no halt at start", led6_r === 1'b0);
        wait_rx(21, 6.0e6);
        for (int i = 0; i < 21; i++)
            check("banner text", rx_log[i] === BANNER[8*(BANNER_N-1-i) +: 8]);

        // LED counter: two steps, 1 ms apart. The polling loop adds under 3 us of jitter.
        @(led); @(led) t_led = $realtime; led0 = led;
        @(led);
        check("LED step is 1 ms", $realtime - t_led > 0.997e6 && $realtime - t_led < 1.003e6);
        check("LED counts up", led === led0 + 4'd1);

        // Switches to LEDs while btn[1] is held; the other buttons must not matter
        btn = 4'b1110; sw = 4'b0101; #10000 check("LEDs = switches 5", led === 4'b0101);
        sw = 4'b1010;                #10000 check("LEDs = switches A", led === 4'b1010);
        btn = 4'b1100;               #10000 check("LEDs = counter", led !== 4'b1010);
        btn = 4'b0000;

        // Echo, including back-to-back bytes
        send(8'h41); send(8'h00); send(8'hFF); send(8'h5A);
        wait_rx(25, 1.0e6);
        check("echo", rx_log[21] === 8'h41 && rx_log[22] === 8'h00 &&
                      rx_log[23] === 8'hFF && rx_log[24] === 8'h5A);

        // Reset button: LEDs go dark, then the program starts over
        rx_abort = 1; btn[0] = 1; #20000;
        check("LEDs off in reset", led === 4'b0000);
        check("TXD idle in reset", txd === 1'b1);
        rx_abort = 0; rx_n = 0; btn[0] = 0;
        wait_rx(3, 1.0e6);
        check("restart after reset", rx_log[0] === "R" && rx_log[1] === "I" && rx_log[2] === "S");

        check("demo never halts", halted_pulses == 0);
        check("bus error lights LED6", fault_pulses > 10);
        check("fault instance quiet", led_f === 4'b0 && txd_f === 1'b1 && eth_f === 1'b1);
        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
        $finish;
    end
    initial begin #20.0e6; $display("RESULT: FAIL (timeout)"); $finish; end
endmodule
