`timescale 1ns / 1ps
module tb_ahb_uart;
`include "tb_common.svh"
    localparam logic [31:0] BASE = 32'h4000_2000,
        TX = BASE, RX = BASE + 4, STAT = BASE + 8, CTRL = BASE + 12, DIV = BASE + 16;
    localparam int TXRDY = 0, TXIDLE = 1, RXVLD = 2, RXFULL = 3, RXOVR = 4, FERR = 5, TXOVR = 6;

    logic uart_rxd, uart_txd, irq;
    logic wire_loop = 1'b0, ext_rxd = 1'b1;
    assign uart_rxd = wire_loop ? uart_txd : ext_rxd;

    ahb_uart dut (.*);

    logic pin_must_idle = 1'b0;
    always @(posedge HCLK)
        if (pin_must_idle && uart_txd !== 1'b1) bfm.check("pin idle in loopback", 0, 1);

    // Independent line model: sends on ext_rxd with its own bit time.
    task automatic line_send(logic [7:0] b, real bit_ns, logic stop = 1'b1);
        ext_rxd = 1'b0; #(bit_ns);
        for (int i = 0; i < 8; i++) begin ext_rxd = b[i]; #(bit_ns); end
        ext_rxd = stop; #(bit_ns);
        ext_rxd = 1'b1;
    endtask

    // Independent line model: decodes uart_txd and checks start/stop levels.
    task automatic line_recv(output logic [7:0] b, input real bit_ns);
        @(negedge uart_txd);
        #(bit_ns/2) bfm.check("start bit", {31'd0, uart_txd}, 0);
        for (int i = 0; i < 8; i++) begin #(bit_ns) b[i] = uart_txd; end
        #(bit_ns) bfm.check("stop bit", {31'd0, uart_txd}, 1);
    endtask

    task automatic wait_status(int b, logic v);
        logic [31:0] s;
        int tries = 0;
        do begin
            bfm.read(STAT, s);
            tries++;
        end while (s[b] !== v && tries < 20000);
        if (s[b] !== v) bfm.check($sformatf("timeout on STATUS[%0d]", b), 0, 1);
    endtask

    task automatic expect_byte(string what, logic [7:0] b);
        wait_status(RXVLD, 1'b1);
        bfm.read_check(what, RX, {23'd0, 1'b1, b});
    endtask

    // 256 values through a loopback, keeping several bytes in flight.
    task automatic loop_all(string what);
        for (int i = 0; i < 256; i += 8) begin
            wait_status(TXIDLE, 1'b1);
            for (int k = 0; k < 8; k++) bfm.write(TX, i + k);
            for (int k = 0; k < 8; k++) expect_byte(what, 8'(i + k));
        end
    endtask

    initial begin
        logic [31:0] s;
        logic [7:0]  b;
        time         t0;
        reset_dut();

        bfm.read_check("reset DIV (100 MHz / 115200)", DIV, 868);
        bfm.read_check("reset CTRL", CTRL, 32'h3);
        bfm.read_check("reset STAT", STAT, 32'h3);
        bfm.read_check("empty RXDATA", RX, 0);
        bfm.check("txd idle", {31'd0, uart_txd}, 1);

        // Default baud, real bit time, both directions against the line model.
        fork
            bfm.write(TX, 32'h55);
            line_recv(b, 8680.0);
        join
        bfm.check("TX at 115200", {24'd0, b}, 32'h55);
        line_send(8'hA7, 1.0e9/115200.0);
        expect_byte("RX at 115200", 8'hA7);

        // Faster divisor from here on.
        bfm.write(DIV, 32'd16);
        bfm.read_check("DIV", DIV, 16);
        wait_status(TXIDLE, 1'b1);

        // Bit time on the pin: 0x55 has an edge every bit; 9 bits from first fall to last rise.
        fork
            bfm.write(TX, 32'h55);
            begin
                @(negedge uart_txd) t0 = $time;
                repeat (5) @(posedge uart_txd);
                bfm.check("9 bit times", 32'(($time - t0)), 9*16*10);
            end
        join
        wait_status(TXIDLE, 1'b1);

        // Pin loopback (through the synchroniser), then internal loopback.
        wire_loop = 1'b1;
        loop_all("pin loopback");
        wire_loop = 1'b0;
        bfm.write(CTRL, 32'h13);
        pin_must_idle = 1'b1;
        loop_all("internal loopback");
        pin_must_idle = 1'b0;
        bfm.write(CTRL, 32'h3);

        // Baud mismatch tolerance, random data, ±3 %.
        for (int i = 0; i < 40; i++) begin
            b = 8'($urandom);
            line_send(b, (i % 2) ? 160.0*1.03 : 160.0*0.97);
            expect_byte("baud tolerance", b);
        end

        // Short glitch is not a start bit.
        ext_rxd = 1'b0; #50 ext_rxd = 1'b1; #2000;
        bfm.read_check("glitch ignored", STAT, 32'h3);

        // Framing error: byte dropped, flag set, W1C, receiver recovers.
        line_send(8'h3C, 160.0, 1'b0); #400;
        bfm.read_check("frame error", STAT, 32'h3 | (1 << FERR));
        bfm.write(STAT, 1 << FERR);
        bfm.read_check("frame error cleared", STAT, 32'h3);
        line_send(8'hC3, 160.0);
        expect_byte("after frame error", 8'hC3);

        // RX overrun: 17th byte dropped, the first 16 survive.
        for (int i = 0; i < 17; i++) line_send(8'(8'h80 + i), 160.0);
        #400;
        bfm.read_check("overrun flags", STAT, 32'h3 | (1 << RXVLD) | (1 << RXFULL) | (1 << RXOVR));
        // Reading another lane of RXDATA must not pop.
        bfm.read(RX + 1, s, bfm.BYTE);
        // A stretched address phase pops exactly once.
        bfm.add(bfm.OTHER, 0, 0, bfm.WORD, 0, 5);
        bfm.add(bfm.MINE,  0, RX, bfm.WORD, 0);
        bfm.add(bfm.IDLE,  0, RX, bfm.WORD, 0);
        bfm.run();
        bfm.check("pop once", bfm.op_rd[1], 32'h180);
        for (int i = 1; i < 16; i++) bfm.read_check("overrun data", RX, 32'h180 + i);
        bfm.read_check("then empty", RX, 0);
        bfm.write(STAT, 32'h7F);
        bfm.read_check("overrun cleared", STAT, 32'h3);

        // TX FIFO full: with TX disabled 16 fit, the 17th is dropped and flagged.
        bfm.write(CTRL, 32'h2);
        for (int i = 0; i < 17; i++) bfm.write(TX, 8'h40 + i);
        bfm.read_check("tx full", STAT, 1 << TXOVR);
        bfm.write(STAT, 1 << TXOVR);
        wire_loop = 1'b1;
        bfm.write(CTRL, 32'h3);
        for (int i = 0; i < 16; i++) expect_byte("queued tx", 8'(8'h40 + i));
        #4000;
        bfm.read_check("17th not sent", STAT, 32'h3);
        wire_loop = 1'b0;

        // Interrupts
        bfm.check("irq off", {31'd0, irq}, 0);
        bfm.write(CTRL, 32'h7);
        line_send(8'h99, 160.0); #100;
        bfm.check("rx irq", {31'd0, irq}, 1);
        expect_byte("rx irq data", 8'h99);
        @(posedge HCLK);
        bfm.check("rx irq clears on read", {31'd0, irq}, 0);
        bfm.write(CTRL, 32'hB);
        @(posedge HCLK);
        bfm.check("tx empty irq", {31'd0, irq}, 1);

        // RX disabled
        bfm.write(CTRL, 32'h1);
        line_send(8'h77, 160.0); #100;
        bfm.read_check("rx disabled", STAT, 32'h3);

        bfm.finish_test("ahb_uart");
    end
endmodule
