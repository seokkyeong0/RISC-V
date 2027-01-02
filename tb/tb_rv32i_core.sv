// ---------------------------------------------------------------------------
// Self-checking testbench for rv32i_core.
//
//  1. Directed tests: hand-written expected values for every RV32I instruction,
//     hazards, flushes, traps, reset and cycle counts.
//  2. Lockstep: an instruction-set model in this file executes the same program
//     and every retired instruction and every data-port transfer is compared.
//  3. Constrained-random programs, checked by the lockstep model.
//  4. Traps with a handler: CSR instructions, every exception, and interrupts
//     at every cycle of a program. The model also decides for every instruction
//     whether it had to be interrupted, so late and spurious ones are errors.
//
// Every directed program (except the cycle-count ones) and every random program
// runs with 0, 1 (AHB-like) and random 0..5 data-port wait states.
//
// Plusargs: +SEEDS=<n> random programs per wait mode (default 200)
//           +SEED=<n>  first seed (default 1)      +VERBOSE  +DUMP
// ---------------------------------------------------------------------------
`timescale 1ns / 1ps

module tb_rv32i_core;
    localparam int unsigned IWORDS    = 4096;
    localparam int unsigned DWORDS    = 1024;
    localparam logic [31:0] DBASE     = 32'h2000_0000;
    localparam int          MAXCYCLES = 20000;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    always #5 clk = ~clk;       // 100 MHz

    // ------------------------------------------------------------- DUT ----
    wire        imem_en, dmem_req, dmem_we, dmem_ready, dmem_err, halted;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata, dmem_rdata, trap_pc;
    wire [1:0]  dmem_size;
    wire [3:0]  trap_cause;
    logic [31:0] imem_rdata;

    // Interrupt lines. A store to DBASE + 0x400 clears those with wdata = 1.
    logic irq_t = 1'b0, irq_e = 1'b0;
    logic irq_random = 1'b0;            // toggle both lines at random
    int   irq_at = -1;                  // raise irq_which at this cycle
    logic [1:0] irq_which = 2'b00;      // {external, timer}
    logic [1:0] tb_mip = 2'b00;         // expected {MEIP, MTIP}
    always @(posedge clk) tb_mip <= rst_n ? {irq_e, irq_t} : 2'b00;

    rv32i_core #(.RESET_PC(32'h0000_0000)) dut (
        .clk(clk), .rst_n(rst_n),
        .imem_en(imem_en), .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_req(dmem_req), .dmem_we(dmem_we), .dmem_size(dmem_size),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .dmem_ready(dmem_ready), .dmem_err(dmem_err),
        .irq_timer(irq_t), .irq_external(irq_e),
        .halted(halted), .trap_cause(trap_cause), .trap_pc(trap_pc)
    );

    // ----------------------------------------------------- memory models ---
    logic [31:0] imem [0:IWORDS-1];
    logic [31:0] dmem [0:DWORDS-1];

    always @(posedge clk)
        if (imem_en) imem_rdata <= imem[imem_addr[13:2]];

    int   wait_mode = 0;        // 0: none, 1: always one, 2: random 0..5
    int   wait_cnt  = 0;
    logic [31:0] garbage = 32'hDEAD_BEEF;

    function automatic int next_wait(input int mode);
        case (mode)
            0:       next_wait = 0;
            1:       next_wait = 1;
            default: next_wait = int'($urandom_range(5, 0));
        endcase
    endfunction

    wire d_in_range = (dmem_addr[31:12] == DBASE[31:12]);
    assign dmem_ready = dmem_req && (wait_cnt == 0);
    // Garbage data and a false error are driven whenever ready is low.
    assign dmem_err   = dmem_ready ? !d_in_range : 1'b1;
    assign dmem_rdata = (dmem_ready && d_in_range && !dmem_we) ? dmem[dmem_addr[11:2]] : garbage;

    function automatic logic [3:0] strobe(input logic [1:0] size, input logic [1:0] a);
        case (size)
            2'b00:   strobe = 4'b0001 << a;
            2'b01:   strobe = 4'b0011 << a;
            default: strobe = 4'b1111;
        endcase
    endfunction

    // -------------------------------------------------------- scoreboard ---
    int errors = 0, checks = 0, tests = 0;
    string tname = "";

    task automatic fail(input string msg);
        errors++;
        if (errors <= 30)
            $display("  [FAIL] %s (wait_mode %0d, t=%0t): %s", tname, wait_mode, $time, msg);
        if (errors == 200) begin
            $display("too many errors, stopping");
            $display("RESULT: FAIL");
            $finish;
        end
    endtask

    task automatic check32(input string what, input logic [31:0] got, input logic [31:0] exp);
        checks++;
        if (got !== exp) fail($sformatf("%s: got %08x, expected %08x", what, got, exp));
    endtask

    // -------------------------------------------- instruction-set model ---
    logic [31:0] m_x [0:31];
    logic [31:0] m_mem [0:DWORDS-1];
    logic [31:0] m_pc;
    // Results of the last step
    logic        r_trap, r_wr, r_mem, r_mwe;
    logic [3:0]  r_cause;
    logic [4:0]  r_rd;
    logic [31:0] r_val, r_maddr, r_mdata;
    logic [1:0]  r_msize;
    int          cov [0:47];    // retired instructions by mnemonic
    // CSRs
    logic        c_mie, c_mpie, c_mtie, c_meie;
    logic [31:0] c_mtvec, c_mepc, c_mcause, c_mscratch;
    logic [1:0]  i_mip;         // {MEIP, MTIP} when the instruction left EX

    function automatic logic m_irq_due(input logic [1:0] mip);
        m_irq_due = c_mie && ((mip[1] && c_meie) || (mip[0] && c_mtie));
    endfunction

    task automatic iss_reset;
        m_pc = 0;  c_mie = 0;  c_mpie = 0;  c_mtie = 0;  c_meie = 0;
        c_mtvec = 0;  c_mepc = 0;  c_mcause = 0;  c_mscratch = 0;
    endtask

    task automatic iss_enter_trap(input logic [31:0] cause);
        c_mepc = m_pc;  c_mcause = cause;  c_mpie = c_mie;  c_mie = 0;
        m_pc = c_mtvec;
    endtask

    // Returns the old value; ok = 0 for an illegal access.
    task automatic iss_csr(input logic [31:0] i, a, output logic [31:0] old, output logic ok);
        logic [31:0] opnd, nv;
        logic wr;
        opnd = i[14] ? {27'b0, i[19:15]} : a;
        wr = (i[13:12] == 2'b01) || (i[19:15] != 0);
        ok = (i[13:12] != 2'b00) && !(wr && i[31:30] == 2'b11);
        old = 0;
        case (i[31:20])
            12'h300: old = 32'h1800 | (32'(c_mpie) << 7) | (32'(c_mie) << 3);
            12'h301: old = 32'h4000_0100;
            12'h304: old = (32'(c_meie) << 11) | (32'(c_mtie) << 7);
            12'h305: old = c_mtvec;
            12'h340: old = c_mscratch;
            12'h341: old = c_mepc;
            12'h342: old = c_mcause;
            12'h344: old = (32'(i_mip[1]) << 11) | (32'(i_mip[0]) << 7);
            12'h310, 12'h343, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: ;
            default: ok = 0;
        endcase
        nv = (i[13:12] == 2'b01) ? opnd : (i[13:12] == 2'b10) ? (old | opnd) : (old & ~opnd);
        if (ok && wr)
            case (i[31:20])
                12'h300: begin c_mpie = nv[7]; c_mie = nv[3]; end
                12'h304: begin c_meie = nv[11]; c_mtie = nv[7]; end
                12'h305: c_mtvec = nv & ~32'd3;
                12'h340: c_mscratch = nv;
                12'h341: c_mepc = nv & ~32'd3;
                12'h342: c_mcause = nv & 32'h8000_000F;
                default: ;
            endcase
    endtask

    task automatic iss_step;
        logic [31:0] i, a, b, npc, ea, w, val;
        logic signed [31:0] sa, sb;
        logic [2:0]  f3;
        int imm_i, imm_s, imm_b, imm_j;
        int c;
        logic taken, ok;
        i = imem[m_pc[13:2]];
        a = m_x[i[19:15]];  b = m_x[i[24:20]];  sa = a;  sb = b;
        f3 = i[14:12];
        imm_i = $signed(i) >>> 20;
        imm_s = (($signed(i) >>> 25) << 5) | int'(i[11:7]);
        imm_b = (($signed(i) >>> 31) << 12) | (int'(i[7]) << 11) | (int'(i[30:25]) << 5) | (int'(i[11:8]) << 1);
        imm_j = (($signed(i) >>> 31) << 20) | (int'(i[19:12]) << 12) | (int'(i[20]) << 11) | (int'(i[30:21]) << 1);
        r_trap = 0; r_wr = 0; r_mem = 0; r_mwe = 0; r_cause = 0;
        r_rd = i[11:7]; r_val = 0; r_maddr = 0; r_mdata = 0; r_msize = f3[1:0];
        npc = m_pc + 4;  c = -1;  val = 0;  ea = 0;  w = 0;  taken = 0;

        casez (i)
            32'b?????????????????????????0110111: begin c=0; r_wr=1; val = i & 32'hFFFF_F000; end
            32'b?????????????????????????0010111: begin c=1; r_wr=1; val = m_pc + (i & 32'hFFFF_F000); end
            32'b?????????????????????????1101111: begin c=2; r_wr=1; val = npc; npc = m_pc + imm_j; end
            32'b?????????????????000?????1100111: begin c=3; r_wr=1; val = npc; npc = (a + imm_i) & ~32'd1; end
            32'b?????????????????000?????1100011: begin c=4; taken = (a == b); end
            32'b?????????????????001?????1100011: begin c=5; taken = (a != b); end
            32'b?????????????????100?????1100011: begin c=6; taken = (sa < sb); end
            32'b?????????????????101?????1100011: begin c=7; taken = (sa >= sb); end
            32'b?????????????????110?????1100011: begin c=8; taken = (a < b); end
            32'b?????????????????111?????1100011: begin c=9; taken = (a >= b); end
            32'b?????????????????000?????0000011: c=10;
            32'b?????????????????001?????0000011: c=11;
            32'b?????????????????010?????0000011: c=12;
            32'b?????????????????100?????0000011: c=13;
            32'b?????????????????101?????0000011: c=14;
            32'b?????????????????000?????0100011: c=15;
            32'b?????????????????001?????0100011: c=16;
            32'b?????????????????010?????0100011: c=17;
            32'b?????????????????000?????0010011: begin c=18; r_wr=1; val = a + imm_i; end
            32'b?????????????????010?????0010011: begin c=19; r_wr=1; val = (sa < imm_i) ? 1 : 0; end
            32'b?????????????????011?????0010011: begin c=20; r_wr=1; val = (a < $unsigned(imm_i)) ? 1 : 0; end
            32'b?????????????????100?????0010011: begin c=21; r_wr=1; val = a ^ imm_i; end
            32'b?????????????????110?????0010011: begin c=22; r_wr=1; val = a | imm_i; end
            32'b?????????????????111?????0010011: begin c=23; r_wr=1; val = a & imm_i; end
            32'b0000000??????????001?????0010011: begin c=24; r_wr=1; val = a << i[24:20]; end
            32'b0000000??????????101?????0010011: begin c=25; r_wr=1; val = a >> i[24:20]; end
            32'b0100000??????????101?????0010011: begin c=26; r_wr=1; val = sa >>> i[24:20]; end
            32'b0000000??????????000?????0110011: begin c=27; r_wr=1; val = a + b; end
            32'b0100000??????????000?????0110011: begin c=28; r_wr=1; val = a - b; end
            32'b0000000??????????001?????0110011: begin c=29; r_wr=1; val = a << b[4:0]; end
            32'b0000000??????????010?????0110011: begin c=30; r_wr=1; val = (sa < sb) ? 1 : 0; end
            32'b0000000??????????011?????0110011: begin c=31; r_wr=1; val = (a < b) ? 1 : 0; end
            32'b0000000??????????100?????0110011: begin c=32; r_wr=1; val = a ^ b; end
            32'b0000000??????????101?????0110011: begin c=33; r_wr=1; val = a >> b[4:0]; end
            32'b0100000??????????101?????0110011: begin c=34; r_wr=1; val = sa >>> b[4:0]; end
            32'b0000000??????????110?????0110011: begin c=35; r_wr=1; val = a | b; end
            32'b0000000??????????111?????0110011: begin c=36; r_wr=1; val = a & b; end
            32'b?????????????????000?????0001111: c=37;
            32'h0000_0073: begin c=38; r_trap=1; r_cause=11; end
            32'h0010_0073: begin c=39; r_trap=1; r_cause=3;  end
            32'h3020_0073: begin c=46; npc = c_mepc; c_mie = c_mpie; c_mpie = 1; end
            32'h1050_0073: c=47;
            32'b?????????????????000?????1110011: begin r_trap=1; r_cause=2; end
            32'b?????????????????????????1110011: begin
                iss_csr(i, a, val, ok);
                if (ok) begin c = (f3 < 4) ? 39 + int'(f3) : 38 + int'(f3); r_wr = 1; end  // 40..45
                else    begin r_trap=1; r_cause=2; end
            end
            default:       begin r_trap=1; r_cause=2; end
        endcase

        if (c >= 4 && c <= 9 && taken) npc = m_pc + imm_b;
        if (c >= 2 && c <= 9 && npc[1:0] != 0) begin r_trap=1; r_cause=0; end

        if (c >= 10 && c <= 17) begin
            r_mwe = (c >= 15);
            ea = a + (r_mwe ? imm_s : imm_i);
            if ((f3[1:0]==1 && ea[0]) || (f3[1:0]==2 && ea[1:0]!=0)) begin
                r_trap=1; r_cause = r_mwe ? 6 : 4;
            end else begin
                r_mem = 1;  r_maddr = ea;  r_mdata = b;
                if (ea < DBASE || ea >= DBASE + 4*DWORDS) begin
                    r_trap=1; r_cause = r_mwe ? 7 : 5;
                end else begin
                    w = m_mem[ea[11:2]];
                    if (r_mwe) begin
                        case (f3[1:0])
                            0: w[8*ea[1:0] +: 8]   = b[7:0];
                            1: w[16*ea[1] +: 16]   = b[15:0];
                            default: w = b;
                        endcase
                        m_mem[ea[11:2]] = w;
                    end else begin
                        r_wr = 1;
                        case (c)
                            10: begin val = (w >> (8*ea[1:0])) & 32'hFF;   if (val >= 128)   val = val - 256; end
                            11: begin val = (w >> (8*ea[1:0])) & 32'hFFFF; if (val >= 32768) val = val - 65536; end
                            13: val = (w >> (8*ea[1:0])) & 32'hFF;
                            14: val = (w >> (8*ea[1:0])) & 32'hFFFF;
                            default: val = w;
                        endcase
                    end
                end
            end
        end

        if (r_rd == 0) r_wr = 0;
        if (r_trap) r_wr = 0;
        r_val = val;
        if (c >= 0) cov[c]++;
        if (!r_trap) begin
            if (r_wr) m_x[r_rd] = val;
            m_pc = npc;
        end
    endtask

    // ------------------------------------------- monitor (every posedge) ---
    logic [31:0] wb_pc;                 // PC of the instruction in WB
    logic        t_v [0:7];             // FIFO of completed data transfers
    logic        t_we [0:7];
    logic [1:0]  t_size [0:7];
    logic [31:0] t_addr [0:7], t_data [0:7];
    int          t_wp = 0, t_rp = 0;
    logic        p_wait = 1'b0, p_we;
    logic [1:0]  p_size;
    logic [31:0] p_addr, p_wdata;
    int total_retired = 0;
    int cycle = 0, retired = 0, first_retire = 0, halt_cycle = 0;
    // Hazard events that must be seen at least once
    int ev_fwd_mem_a=0, ev_fwd_mem_b=0, ev_fwd_wb_a=0, ev_fwd_wb_b=0, ev_both=0,
        ev_loaduse=0, ev_redirect=0, ev_wait=0, ev_wait_fwd_wb=0, ev_wait_redirect=0,
        ev_back2back=0;
    int ev_irq=0, ev_irq_taken=0, ev_irq_load=0, ev_irq_store=0, ev_irq_csr=0, ev_irq_stall=0,
        ev_irq_exc=0, ev_irq_fault=0, ev_irq_loaduse=0, ev_irq_ext=0, ev_irq_after_mret=0, ev_exc=0;
    int trap_cycle = 0, handler_cycle = 0, n_irq = 0;
    logic trap_p = 1'b0, trap_irq, wait_handler = 1'b0, mret_p = 1'b0;
    logic [1:0] trap_mip, mem_mip, wb_mip;
    logic p_done = 1'b0;
    logic [4:0] ex_rs1;                 // rs1 of the instruction in EX
    always @(posedge clk) if (!dut.stall_all) ex_rs1 <= dut.id_rs1;

    task automatic check_transfer;      // against the last iss_step
        if (t_rp == t_wp) fail($sformatf("no data transfer for memory instruction at pc %08x", wb_pc));
        else begin
            check32("transfer we",   {31'b0, t_we[t_rp % 8]},   {31'b0, r_mwe});
            check32("transfer size", {30'b0, t_size[t_rp % 8]}, {30'b0, r_msize});
            check32("transfer addr", t_addr[t_rp % 8], r_maddr);
            if (r_mwe)
                case (r_msize)          // all lanes carry the replicated data
                    2'b00:   check32("wdata lanes", t_data[t_rp % 8], {4{r_mdata[7:0]}});
                    2'b01:   check32("wdata lanes", t_data[t_rp % 8], {2{r_mdata[15:0]}});
                    default: check32("wdata lanes", t_data[t_rp % 8], r_mdata);
                endcase
            t_rp++;
        end
    endtask

    // A trap left EX or MEM one cycle ago and everything older has retired now.
    task automatic check_trap;
        logic [31:0] cause;
        if (trap_irq) begin
            checks++;
            if (!m_irq_due(trap_mip)) fail($sformatf("interrupt at pc %08x, none is due", m_pc));
            cause = (trap_mip[1] && c_meie) ? 32'h8000_000B : 32'h8000_0007;
        end else begin
            i_mip = trap_mip;
            iss_step();
            if (!r_trap) fail($sformatf("pc %08x trapped, model does not", m_pc));
            if (r_mem) check_transfer();
            cause = {28'b0, r_cause};
        end
        iss_enter_trap(cause);
        check32("mepc", {dut.u_csr.mepc, 2'b00}, c_mepc);
        check32("mcause", {dut.u_csr.mcause_irq, 27'b0, dut.u_csr.mcause_code}, c_mcause);
        check32("handler address", dut.sys_target, c_mtvec);
        check32("mstatus MPIE, MIE", {30'b0, dut.u_csr.mst_mpie, dut.u_csr.mst_mie}, {30'b0, c_mpie, c_mie});
        checks++;
        if (!dut.sys_redirect) fail("no jump to the handler");
    endtask

    always @(posedge clk) begin
        garbage <= $urandom;
        if (!rst_n) begin
            wait_cnt <= next_wait(wait_mode);
            p_wait = 0; p_done = 0; t_wp = 0; t_rp = 0;
            cycle = 0; retired = 0; first_retire = 0; halt_cycle = 0;
            trap_p = 0; wait_handler = 0; mret_p = 0; n_irq = 0;
            irq_t <= 0; irq_e <= 0;
        end else begin
            cycle++;
            // --- protocol
            if (p_wait) begin
                checks++;
                if (!dmem_req || dmem_we !== p_we || dmem_size !== p_size || dmem_addr !== p_addr ||
                    (p_we && dmem_wdata !== p_wdata)) fail("data request changed while waiting");
            end
            if (^{imem_en, dmem_req, halted} === 1'bx) fail("X on a control output");
            if (imem_en && imem_addr[1:0] != 0) fail("imem_addr not word aligned");
            if (halted && (imem_en || dmem_req)) fail("bus activity after halt");
            if (dmem_req && ((dmem_size == 1 && dmem_addr[0]) || (dmem_size == 2 && dmem_addr[1:0] != 0)
                             || dmem_size == 3)) fail("misaligned or reserved-size request");
            p_wait = dmem_req && !dmem_ready;
            p_we = dmem_we; p_size = dmem_size; p_addr = dmem_addr; p_wdata = dmem_wdata;

            // --- hazard events
            if (dut.ex_valid) begin
                if (dut.fwd_a == 2 && dut.ex_is_branch) ev_fwd_mem_a++;
                if (dut.fwd_b == 2 && dut.ex_is_branch) ev_fwd_mem_b++;
                if (dut.fwd_a == 1 && dut.ex_is_branch) ev_fwd_wb_a++;
                if (dut.fwd_b == 1 && dut.ex_is_store)  ev_fwd_wb_b++;
                if (dut.fwd_a == 2 && dut.wb_valid && dut.wb_rd_we && dut.wb_rd == ex_rs1) ev_both++;
                if (dut.stall_all && dut.fwd_a == 1) ev_wait_fwd_wb++;
                if (dut.stall_all && dut.ex_redirect) ev_wait_redirect++;
                if (dut.ex_redirect && !dut.stall_all) ev_redirect++;
            end
            if (dut.stall_front && !dut.stall_all) ev_loaduse++;
            if (dut.stall_all) ev_wait++;
            if (p_done && dmem_req) ev_back2back++;
            p_done = dmem_req && dmem_ready;

            // --- retirement, in lockstep with the model
            if (dut.wb_valid && !dut.stall_all) begin
                if (retired == 0) first_retire = cycle;
                retired++;  total_retired++;
                checks++;
                if (wb_pc !== m_pc) fail($sformatf("retired pc %08x, model pc %08x", wb_pc, m_pc));
                if (m_irq_due(wb_mip)) fail($sformatf("pc %08x retired, but an interrupt was due", wb_pc));
                i_mip = wb_mip;
                iss_step();
                if (r_trap) fail($sformatf("pc %08x retired, model traps with cause %0d", wb_pc, r_cause));
                if ((dut.wb_rd_we && dut.wb_rd != 0) !== r_wr)
                    fail($sformatf("pc %08x: register write enable mismatch", wb_pc));
                else if (r_wr) begin
                    check32($sformatf("pc %08x rd", wb_pc), {27'b0, dut.wb_rd}, {27'b0, r_rd});
                    check32($sformatf("pc %08x x%0d", wb_pc, r_rd), dut.wb_data, r_val);
                end
                if (r_mem) check_transfer();
            end
            if (!dut.stall_all) begin wb_pc = dut.mem_pc; wb_mip = mem_mip; mem_mip = tb_mip; end

            // --- traps. Without a handler the core halts, see check_final.
            if (wait_handler && dut.ex_valid) begin handler_cycle = cycle; wait_handler = 0; end
            if (trap_p) begin
                checks++;
                if (halted !== (c_mtvec == 0)) fail("halted does not match mtvec = 0");
                if (!halted) check_trap();
            end
            trap_p = dut.u_csr.trap_valid;  trap_irq = dut.u_csr.trap_is_irq;  trap_mip = tb_mip;
            if (trap_p) begin
                if (trap_irq) begin
                    trap_cycle = cycle;  wait_handler = 1;
                    n_irq++;  ev_irq++;
                    if (tb_mip[1])           ev_irq_ext++;
                    if (dut.ex_redirect)     ev_irq_taken++;
                    if (dut.ex_is_load)      ev_irq_load++;
                    if (dut.ex_is_store)     ev_irq_store++;
                    if (dut.ex_csr_we)       ev_irq_csr++;
                    if (dut.ex_exc)          ev_irq_exc++;
                    if (dut.stall_front)     ev_irq_loaduse++;
                    if (mret_p)              ev_irq_after_mret++;
                end else begin
                    ev_exc++;
                    if (dut.mem_fault && dut.ex_irq) ev_irq_fault++;
                end
            end
            if (dut.stall_all && dut.ex_irq) ev_irq_stall++;
            if (dut.ex_valid && !dut.stall_all) mret_p = dut.ex_is_mret && !trap_p;

            // --- interrupt lines
            if (dmem_req && dmem_ready && dmem_we && dmem_addr == DBASE + 32'h400) begin
                if (dmem_wdata[0]) irq_t <= 0;
                if (dmem_wdata[1]) irq_e <= 0;
            end
            if (cycle == irq_at) begin
                if (irq_which[0]) irq_t <= 1;
                if (irq_which[1]) irq_e <= 1;
            end
            if (irq_random) begin
                if ($urandom_range(irq_t ? 9 : 39, 0) == 0) irq_t <= !irq_t;
                if ($urandom_range(irq_e ? 9 : 59, 0) == 0) irq_e <= !irq_e;
            end

            // --- data memory
            if (dmem_req && dmem_ready) begin
                t_we[t_wp % 8] = dmem_we;     t_size[t_wp % 8] = dmem_size;
                t_addr[t_wp % 8] = dmem_addr; t_data[t_wp % 8] = dmem_wdata;
                t_wp++;
                if (dmem_we && d_in_range)
                    for (int k = 0; k < 4; k++)
                        if (((strobe(dmem_size, dmem_addr[1:0]) >> k) & 4'b0001) != 0)
                            dmem[dmem_addr[11:2]][8*k +: 8] <= dmem_wdata[8*k +: 8];
                wait_cnt <= next_wait(wait_mode);
            end else if (dmem_req) wait_cnt <= wait_cnt - 1;

            if (halted && halt_cycle == 0) halt_cycle = cycle;
        end
    end

    // --------------------------------------------------------- assembler ---
    int ip;             // next word index
    localparam logic [31:0] ECALL = 32'h0000_0073, EBREAK = 32'h0010_0073, NOP = 32'h0000_0013,
                            MRET = 32'h3020_0073, WFI = 32'h1050_0073;
    localparam int RW = 1, RS = 2, RC = 3, RWI = 5, RSI = 6, RCI = 7;       // CSR funct3
    localparam int MSTATUS = 'h300, MIE = 'h304, MTVEC = 'h305, MSCRATCH = 'h340,
                   MEPC = 'h341, MCAUSE = 'h342, MIP = 'h344;

    task automatic e(input logic [31:0] w);  imem[ip] = w;  ip++;  endtask

    function automatic logic [31:0] R(input int f7, f3, rd, rs1, rs2);
        R = {f7[6:0], rs2[4:0], rs1[4:0], f3[2:0], rd[4:0], 7'b0110011};
    endfunction
    function automatic logic [31:0] I(input int f3, rd, rs1, imm);
        I = {imm[11:0], rs1[4:0], f3[2:0], rd[4:0], 7'b0010011};
    endfunction
    function automatic logic [31:0] LD(input int f3, rd, rs1, imm);
        LD = {imm[11:0], rs1[4:0], f3[2:0], rd[4:0], 7'b0000011};
    endfunction
    function automatic logic [31:0] ST(input int f3, rs2, rs1, imm);
        ST = {imm[11:5], rs2[4:0], rs1[4:0], f3[2:0], imm[4:0], 7'b0100011};
    endfunction
    function automatic logic [31:0] BR(input int f3, rs1, rs2, off);
        BR = {off[12], off[10:5], rs2[4:0], rs1[4:0], f3[2:0], off[4:1], off[11], 7'b1100011};
    endfunction
    function automatic logic [31:0] JAL(input int rd, off);
        JAL = {off[20], off[10:1], off[11], off[19:12], rd[4:0], 7'b1101111};
    endfunction
    function automatic logic [31:0] JALR(input int rd, rs1, imm);
        JALR = {imm[11:0], rs1[4:0], 3'b000, rd[4:0], 7'b1100111};
    endfunction
    function automatic logic [31:0] LUI(input int rd, input logic [31:0] v);
        LUI = {v[31:12], rd[4:0], 7'b0110111};
    endfunction
    function automatic logic [31:0] AUIPC(input int rd, input logic [31:0] v);
        AUIPC = {v[31:12], rd[4:0], 7'b0010111};
    endfunction
    function automatic logic [31:0] ADDI(input int rd, rs1, imm);  ADDI = I(0, rd, rs1, imm);  endfunction
    function automatic logic [31:0] ADD (input int rd, rs1, rs2);  ADD  = R(0, 0, rd, rs1, rs2); endfunction
    function automatic logic [31:0] LW  (input int rd, rs1, imm);  LW   = LD(2, rd, rs1, imm);  endfunction
    function automatic logic [31:0] SW  (input int rs2, rs1, imm); SW   = ST(2, rs2, rs1, imm); endfunction

    function automatic logic [31:0] CSR(input int f3, rd, csr, src);    // src: rs1 or immediate
        CSR = {csr[11:0], src[4:0], f3[2:0], rd[4:0], 7'b1110011};
    endfunction

    task automatic li(input int rd, input logic [31:0] v);      // always 2 words
        e(LUI(rd, v + 32'h800));
        e(ADDI(rd, rd, int'(v[11:0])));
    endtask

    // ------------------------------------------------------ test control ---
    task automatic start_program(input string name);
        tname = name;
        ip = 0;
        for (int k = 0; k < IWORDS; k++) imem[k] = 32'h0000_0000;   // illegal
    endtask

    task automatic reset_and_init;
        logic [31:0] v;
        @(negedge clk); rst_n = 1'b0;
        repeat (3) @(negedge clk);
        for (int k = 0; k < DWORDS; k++) begin
            v = 32'hA5A5_0000 + k;
            dmem[k] = v;  m_mem[k] = v;
        end
        iss_reset();
        rst_n = 1'b1;
    endtask

    // Runs until the core halts; expects the given cause at word index `at`.
    task automatic run(input int mode, input int cause, input int at);
        int n;
        tests++;
        wait_mode = mode;
        reset_and_init();
        n = 0;
        while (!halted && n < MAXCYCLES) begin @(negedge clk); n++; end
        if (!halted) fail("timeout: core never halted");
        else check_final(cause, at);
    endtask

    task automatic check_final(input int cause, input int at);
        repeat (4) @(negedge clk);              // drain WB
        check32("trap_pc", trap_pc, 32'(at * 4));
        check32("trap_cause", {28'b0, trap_cause}, 32'(cause));
        check32("model pc at halt", m_pc, trap_pc);
        iss_step();
        check32("model trap", {27'b0, r_trap, r_cause}, {27'b0, 1'b1, trap_cause});
        if (r_mem) begin wb_pc = trap_pc; check_transfer(); end
        if (t_rp != t_wp) fail("extra data transfers");
        for (int k = 1; k < 32; k++) check32($sformatf("final x%0d", k), dut.u_regfile.mem[k], m_x[k]);
        for (int k = 0; k < DWORDS; k++)
            if (dmem[k] !== m_mem[k]) fail($sformatf("memory word %0d: %08x, model %08x", k, dmem[k], m_mem[k]));
    endtask

    task automatic xr(input int r, input logic [31:0] exp);
        check32($sformatf("x%0d", r), dut.u_regfile.mem[r], exp);
    endtask
    task automatic xm(input int idx, input logic [31:0] exp);
        check32($sformatf("mem[%0d]", idx), dmem[idx], exp);
    endtask

    // ---------------------------------------------------- directed tests ---
    task automatic t_alu(input int m);
        start_program("alu");
        li(1, 32'h8000_0005); li(2, 32'h0000_0023);     // shift amount 0x23 -> 3
        e(R(0,0,3,1,2));  e(R(32,0,4,1,2)); e(R(0,1,5,1,2));  e(R(0,2,6,1,2));
        e(R(0,3,7,1,2));  e(R(0,4,8,1,2));  e(R(0,5,9,1,2));  e(R(32,5,10,1,2));
        e(R(0,6,11,1,2)); e(R(0,7,12,1,2));
        e(I(0,13,1,-6));  e(I(2,14,1,-1));  e(I(3,15,2,-1));  e(I(4,16,1,-1));
        e(I(6,17,1,'h7F0)); e(I(7,18,1,-4));
        e(I(1,19,1,31));  e(I(5,20,1,31));  e(I(5,21,1,'h400+31));
        e(R(0,2,22,2,1)); e(R(0,3,23,2,1)); e(I(2,24,2,'h22)); e(I(3,25,2,'h24));
        e(I(5,26,1,0));   e(32'h0FF0_000F); // srli 0, fence
        e(R(32,5,27,2,2)); e(R(32,0,28,0,2));
        e(EBREAK); run(m, 3, ip-1);
        xr(3, 32'h8000_0028); xr(4, 32'h7FFF_FFE2); xr(5, 32'h0000_0028); xr(6, 1);
        xr(7, 0);             xr(8, 32'h8000_0026); xr(9, 32'h1000_0000); xr(10, 32'hF000_0000);
        xr(11, 32'h8000_0027); xr(12, 1);           xr(13, 32'h7FFF_FFFF); xr(14, 1);
        xr(15, 1);            xr(16, 32'h7FFF_FFFA); xr(17, 32'h8000_07F5); xr(18, 32'h8000_0004);
        xr(19, 32'h8000_0000); xr(20, 1);           xr(21, 32'hFFFF_FFFF); xr(22, 0);
        xr(23, 1);            xr(24, 0);            xr(25, 1);            xr(26, 32'h8000_0005);
        xr(27, 4);            xr(28, 32'hFFFF_FFDD);
    endtask

    task automatic t_upper_x0(input int m);
        start_program("lui_auipc_x0");
        e(LUI(1, 32'hFFFF_F000)); e(AUIPC(2, 32'h1234_5000)); e(AUIPC(3, 32'hFFFF_F000));
        e(ADDI(0, 0, 123)); e(ADD(4, 0, 0));            // x0 must not be forwarded
        e(LUI(0, 32'hABCD_E000)); e(NOP); e(ADD(5, 0, 0));
        e(LUI(6, DBASE)); e(LW(0, 6, 0)); e(ADD(7, 0, 0));
        e(ADDI(8, 0, 55)); e(JAL(0, 8)); e(ADDI(8, 0, 1)); e(ADD(9, 0, 0));
        e(EBREAK); run(m, 3, ip-1);
        xr(1, 32'hFFFF_F000); xr(2, 32'h1234_5004); xr(3, 32'hFFFF_F008);
        xr(4, 0); xr(5, 0); xr(7, 0); xr(8, 55); xr(9, 0);
    endtask

    // Each branch sets bit k of x10 when NOT taken and is followed by a poisoned path.
    task automatic t_branches(input int m);
        int f3s [0:5];
        logic [31:0] va [0:4];
        logic [31:0] vb [0:4];
        logic [31:0] exp;
        f3s[0]=0; f3s[1]=1; f3s[2]=4; f3s[3]=5; f3s[4]=6; f3s[5]=7;
        va[0]=32'd5;          vb[0]=32'd5;
        va[1]=32'hFFFF_FFFF;  vb[1]=32'd1;
        va[2]=32'd1;          vb[2]=32'hFFFF_FFFF;
        va[3]=32'h8000_0000;  vb[3]=32'h7FFF_FFFF;
        va[4]=32'd3;          vb[4]=32'd4;
        start_program("branches");
        e(ADDI(10,0,0)); e(ADDI(11,0,1));
        for (int p = 0; p < 5; p++) begin
            li(1, va[p]); li(2, vb[p]);
            for (int f = 0; f < 6; f++) begin
                e(BR(f3s[f], 1, 2, 8)); e(R(0,6,10,10,11)); e(I(1,11,11,1));
            end
        end
        e(EBREAK); run(m, 3, ip-1);
        // not-taken masks, bit order beq bne blt bge bltu bgeu (LSB first)
        // pair0 equal: taken beq,bge,bgeu        -> not taken 010110
        // pair1 -1,1:  taken bne,blt,bgeu        -> not taken 011001
        // pair2 1,-1:  taken bne,bge,bltu        -> not taken 100101
        // pair3 min,max: taken bne,blt,bgeu      -> not taken 011001
        // pair4 3,4:   taken bne,blt,bltu        -> not taken 101001
        exp = {2'b0, 6'b101001, 6'b011001, 6'b100101, 6'b011001, 6'b010110};
        xr(10, exp);
    endtask

    task automatic t_jumps(input int m);
        start_program("jumps");
        e(ADDI(5,0,0));             // 0x00: x5 collects wrong-path writes
        e(JAL(1, 12));              // 0x04 -> 0x10
        e(ADDI(5,0,1)); e(ADDI(5,0,2));
        e(ADDI(2, 0, 'h21));        // 0x10: odd address, bit 0 must be cleared
        e(JALR(3, 2, 0));           // 0x14 -> 0x20, rs1 forwarded from EX/MEM
        e(ADDI(5,0,3)); e(ADDI(5,0,4));
        e(ADDI(4, 0, 7));           // 0x20
        e(JAL(6, 12));              // 0x24 -> 0x30
        e(ADDI(4, 4, 100));         // 0x28 (returned to)
        e(JAL(0, 12));              // 0x2C -> 0x38
        e(ADDI(4, 4, 10));          // 0x30
        e(JALR(6, 6, 0));           // 0x34 -> 0x28, rd == rs1
        e(EBREAK);                  // 0x38
        e(ADDI(5,0,5));
        run(m, 3, 14);
        xr(1, 8); xr(3, 32'h18); xr(4, 117); xr(5, 0); xr(6, 32'h38);
    endtask

    task automatic t_memory(input int m);
        start_program("load_store");
        li(1, DBASE); li(2, 32'h8182_F384);
        e(SW(2,1,0));
        e(LD(0,3,1,0)); e(LD(0,4,1,1)); e(LD(0,5,1,2)); e(LD(0,6,1,3));
        e(LD(4,7,1,0)); e(LD(4,8,1,1)); e(LD(4,9,1,2)); e(LD(4,10,1,3));
        e(LD(1,11,1,0)); e(LD(1,12,1,2)); e(LD(5,13,1,0)); e(LD(5,14,1,2));
        e(LW(15,1,0));
        e(SW(0,1,4)); e(SW(0,1,8)); e(SW(0,1,12));
        e(ST(0,2,1,4)); e(ST(0,2,1,9)); e(ST(0,2,1,14)); e(ST(0,2,1,19));
        e(ST(1,2,1,24)); e(ST(1,2,1,30));
        e(ADDI(16,1,64)); e(SW(2,16,-4)); e(LW(17,16,-4));      // negative offset
        e(ADDI(16,1,2047)); e(ST(0,2,16,-2048+1)); e(LD(4,18,1,0));
        e(EBREAK); run(m, 3, ip-1);
        xr(3, 32'hFFFF_FF84); xr(4, 32'hFFFF_FFF3); xr(5, 32'hFFFF_FF82); xr(6, 32'hFFFF_FF81);
        xr(7, 32'h84); xr(8, 32'hF3); xr(9, 32'h82); xr(10, 32'h81);
        xr(11, 32'hFFFF_F384); xr(12, 32'hFFFF_8182); xr(13, 32'hF384); xr(14, 32'h8182);
        xr(15, 32'h8182_F384); xr(17, 32'h8182_F384); xr(18, 32'h84);
        xm(1, 32'h0000_0084); xm(2, 32'h0000_8400); xm(3, 32'h0084_0000);
        xm(4, 32'h84A5_0004); xm(6, 32'hA5A5_F384); xm(7, 32'hF384_0007); xm(15, 32'h8182_F384);
    endtask

    task automatic t_forwarding(input int m);
        start_program("forwarding");
        e(LUI(31, DBASE));
        e(ADDI(1,0,1)); e(ADD(2,1,1));                          // distance 1, both operands
        e(ADDI(3,0,5)); e(NOP); e(ADD(4,3,3));                  // distance 2
        e(ADDI(5,0,7)); e(NOP); e(NOP); e(ADD(6,5,5));          // distance 3 (WB -> ID)
        e(ADDI(7,0,1)); e(ADDI(7,7,1)); e(ADDI(7,7,1)); e(ADD(8,7,7));  // youngest wins
        e(ADDI(9,0,3)); e(ADDI(10,0,4)); e(R(32,0,11,9,10));    // one from each stage
        e(ADDI(12,0,'h55)); e(SW(12,31,0));                     // store data, distance 1
        e(ADDI(13,0,'h66)); e(NOP); e(SW(13,31,4));             // store data, distance 2
        e(ADDI(14,31,8)); e(SW(12,14,0));                       // store address
        e(JAL(15, 4)); e(ADDI(16,15,0));                        // link value forwarded
        e(LUI(17, 32'h1000_0000)); e(ADDI(17,17,1));            // LUI forwarded
        e(ADDI(18,0,9)); e(BR(1,18,0,8)); e(ADDI(18,0,0));      // branch operand
        e(SW(12,31,'h12*4)); e(ADDI(19,18,0));                  // rd field of a store is no producer
        e(EBREAK); run(m, 3, ip-1);
        xr(2, 2); xr(4, 10); xr(6, 14); xr(8, 6); xr(11, 32'hFFFF_FFFF);
        xm(0, 32'h55); xm(1, 32'h66); xm(2, 32'h55);
        xr(16, 25*4); xr(17, 32'h1000_0001); xr(18, 9); xr(19, 9);
    endtask

    task automatic t_load_use(input int m);
        start_program("load_use");
        e(LUI(31, DBASE));
        e(ADDI(1,0,40)); e(SW(1,31,0)); e(ADDI(2,31,16)); e(SW(2,31,4)); e(ADDI(20,0,0));
        e(LW(3,31,0)); e(ADD(4,3,3));                           // load -> ALU
        e(LW(5,31,0)); e(NOP); e(ADD(6,5,5));                   // distance 2
        e(LW(7,31,0)); e(SW(7,31,8));                           // load -> store data
        e(LW(8,31,4)); e(LW(9,8,0));                            // load -> load address
        e(LW(10,31,4)); e(SW(1,10,4));                          // load -> store address
        e(LW(11,31,0)); e(BR(0,11,1,8)); e(ADDI(20,0,1));       // load -> branch
        e(SW(0,31,12)); e(ADDI(12,0,29*4)); e(SW(12,31,12));
        e(LW(13,31,12)); e(JALR(14,13,0));                      // load -> jalr (word 24 -> 29)
        e(ADDI(20,0,2)); e(ADDI(20,0,3)); e(ADDI(20,0,4)); e(ADDI(20,0,5));
        e(ADDI(3,0,1)); e(LW(3,31,0)); e(ADDI(3,3,1));          // word 29
        e(LW(15,31,0)); e(LW(15,31,4)); e(ADDI(15,15,0));       // back-to-back loads
        e(EBREAK); run(m, 3, ip-1);
        xr(4, 80); xr(6, 80); xm(2, 40); xr(9, 32'hA5A5_0004); xm(5, 40);
        xr(20, 0); xr(14, 25*4); xr(3, 41); xr(15, DBASE + 16);
    endtask

    task automatic t_flush(input int m);
        start_program("flush");
        e(LUI(31, DBASE)); e(ADDI(5,0,0));
        e(BR(0,0,0,12)); e(SW(31,31,0)); e(ADDI(5,0,1));        // store / write in the shadow
        e(BR(0,0,0,12)); e(ECALL); e(EBREAK);                   // traps in the shadow
        e(JAL(1,12)); e(32'hFFFF_FFFF); e(LW(5,31,1));          // illegal / misaligned
        e(BR(0,0,0,12)); e(JAL(0,-44)); e(BR(0,0,0,-48));       // jumps in the shadow
        e(BR(1,0,0,8)); e(BR(0,0,0,8)); e(ADDI(5,0,2));         // not taken then taken
        e(LW(6,31,4)); e(BR(0,0,0,8)); e(ADD(5,6,6));           // taken branch behind a load
        e(BR(0,0,0,4)); e(ADDI(7,0,9));                         // branch to next instruction
        e(EBREAK); run(m, 3, ip-1);
        xr(5, 0); xr(7, 9); xm(0, 32'hA5A5_0000); xr(6, 32'hA5A5_0001);
    endtask

    task automatic t_loop(input int m);     // store 1..10, then sum them
        start_program("loop");
        e(LUI(31, DBASE)); e(ADDI(1,0,1)); e(ADDI(2,31,0)); e(ADDI(3,0,10));
        e(SW(1,2,0)); e(ADDI(2,2,4)); e(ADDI(1,1,1)); e(BR(5,3,1,-12));
        e(ADDI(4,0,0)); e(ADDI(2,31,0));
        e(LW(5,2,0)); e(ADD(4,4,5)); e(ADDI(2,2,4)); e(ADDI(3,3,-1)); e(BR(1,3,0,-16));
        e(EBREAK); run(m, 3, ip-1);
        xr(4, 55); xm(9, 10); xm(10, 32'hA5A5_000A);
    endtask

    // Trap cases: older store completes, younger store and register write do not.
    task automatic t_trap(input int m, input string name, input logic [31:0] w, input int cause);
        start_program(name);
        e(LUI(31, DBASE)); e(ADDI(1,0,77)); e(ADDI(2,0,11)); e(ADDI(4,0,2)); e(LUI(5, 32'h9000_0000));
        e(SW(1,31,0));
        e(w);
        e(SW(1,31,4)); e(ADDI(2,0,99)); e(SW(1,31,8));
        run(m, cause, 6);
        xm(0, 77); xm(1, 32'hA5A5_0001); xm(2, 32'hA5A5_0002); xr(2, 11);
    endtask

    task automatic t_traps(input int m);
        t_trap(m, "ecall",            ECALL, 11);
        t_trap(m, "ebreak",           EBREAK, 3);
        t_trap(m, "illegal zero",     32'h0000_0000, 2);
        t_trap(m, "illegal ones",     32'hFFFF_FFFF, 2);
        t_trap(m, "illegal csr",      CSR(RW,2,'h7C0,1), 2);
        t_trap(m, "illegal csr read", CSR(RS,2,'hC00,0), 2);
        t_trap(m, "read-only csr",    CSR(RSI,2,'hF14,1), 2);
        t_trap(m, "illegal csr f3",   CSR(4,2,MSCRATCH,1), 2);
        t_trap(m, "illegal sret",     32'h1020_0073, 2);
        t_trap(m, "illegal mul",      R(1,0,2,1,1), 2);
        t_trap(m, "illegal sub-sll",  R(32,1,2,1,1), 2);
        t_trap(m, "illegal slli",     I(1,2,1,'h401), 2);
        t_trap(m, "illegal srli",     I(5,2,1,'h201), 2);
        t_trap(m, "illegal ld",       LD(3,2,31,0), 2);
        t_trap(m, "illegal lwu",      LD(6,2,31,0), 2);
        t_trap(m, "illegal sd",       ST(3,1,31,0), 2);
        t_trap(m, "illegal br 2",     BR(2,0,0,8), 2);
        t_trap(m, "illegal br 3",     BR(3,0,0,8), 2);
        t_trap(m, "illegal jalr f3",  32'h0000_9167, 2);
        t_trap(m, "illegal fence.i",  32'h0000_100F, 2);
        t_trap(m, "misaligned lw",    LW(2,31,2), 4);
        t_trap(m, "misaligned lh",    LD(1,2,31,1), 4);
        t_trap(m, "misaligned lhu",   LD(5,2,31,3), 4);
        t_trap(m, "misaligned sw",    SW(1,31,1), 6);
        t_trap(m, "misaligned sh",    ST(1,1,31,3), 6);
        t_trap(m, "misaligned jal",   JAL(2,6), 0);
        t_trap(m, "misaligned jalr",  JALR(2,4,0), 0);
        t_trap(m, "misaligned beq",   BR(0,0,0,6), 0);
        t_trap(m, "bus error load",   LW(2,5,0), 5);
        t_trap(m, "bus error store",  SW(1,5,0), 7);
        // not-taken branch to a misaligned target is no trap
        start_program("untaken misaligned");
        e(ADDI(1,0,1)); e(BR(0,1,0,6)); e(ADDI(2,0,5)); e(EBREAK);
        run(m, 3, 3); xr(2, 5);
        // a bus error is older than a trap or a jump already in EX
        start_program("bus error before ecall");
        e(LUI(5, 32'h9000_0000)); e(LW(2,5,0)); e(ECALL); run(m, 5, 1);
        start_program("bus error before jump");
        e(LUI(5, 32'h9000_0000)); e(SW(2,5,0)); e(JAL(3,16)); run(m, 7, 1);
    endtask

    // Cycles between the first retirement and the halt with a zero-wait memory.
    task automatic measure(input string name, input int n_instr, input int penalty);
        run(0, 3, ip-1);
        // The trap is flagged from EX, i.e. halted rises one cycle before the
        // EBREAK would have retired: (n retired) + penalty.
        check32({name, " retired"}, 32'(retired), 32'(n_instr));
        check32({name, " cycles"}, 32'(halt_cycle - first_retire), 32'(n_instr - 1 + penalty));
    endtask

    task automatic t_timing;
        start_program("cpi straight");
        for (int k = 0; k < 10; k++) e(ADDI(1,1,1));
        e(EBREAK); measure("straight", 10, 0);
        start_program("cpi load-use");
        e(LUI(31,DBASE)); e(LW(1,31,0)); e(ADDI(2,1,1)); e(EBREAK); measure("load-use", 3, 1);
        start_program("cpi load no use");
        e(LUI(31,DBASE)); e(LW(1,31,0)); e(NOP); e(ADDI(2,1,1)); e(EBREAK); measure("load, gap", 4, 0);
        // rs2 field of LUI/ADDI immediates must not cause a false stall
        start_program("cpi false dep");
        e(LUI(31,DBASE)); e(LW(1,31,0)); e(ADDI(2,0,1)); e(LW(8,31,0)); e(LUI(3,32'h0084_0000));
        e(EBREAK); measure("false dependency", 5, 0);
        start_program("cpi taken");
        e(NOP); e(BR(0,0,0,8)); e(NOP); e(NOP); e(EBREAK); measure("taken branch", 3, 2);
        start_program("cpi untaken");
        e(NOP); e(BR(1,0,0,8)); e(NOP); e(NOP); e(EBREAK); measure("untaken branch", 4, 0);
        start_program("cpi jal");
        e(NOP); e(JAL(1,8)); e(NOP); e(NOP); e(EBREAK); measure("jal", 3, 2);
    endtask

    // Every offset bit of JAL and Bxx, both directions. The 16 KB instruction
    // memory aliases, so far targets are checked through the full 32-bit PC.
    task automatic t_far;
        int off;
        for (int j = 0; j < 2; j++)                 // 0: branch, 1: JAL
            for (int k = 3; k <= (j == 1 ? 20 : 12); k++)
                for (int neg = 0; neg < 2; neg++) begin
                    off = (neg == 1 ? -(1 << k) : (1 << k)) + 4;
                    if (!(neg == 0 && k == (j == 1 ? 20 : 12))) begin
                        start_program($sformatf("%s offset %0d", j == 1 ? "jal" : "beq", off));
                        e(j == 1 ? JAL(1, off) : BR(0, 0, 0, off));
                        imem[(off >>> 2) & (IWORDS-1)] = EBREAK;
                        run(0, 3, off >>> 2);
                    end
                end
    endtask

    // Reset asserted while a data access is waiting.
    task automatic t_reset;
        int n;
        start_program("reset during wait");
        e(LUI(31, DBASE)); e(ADDI(1,0,5)); e(SW(1,31,0)); e(LW(2,31,0)); e(ADD(3,2,2)); e(EBREAK);
        wait_mode = 1;
        reset_and_init();
        n = 0;
        while (!(dmem_req && !dmem_ready) && n < 100) begin @(negedge clk); n++; end
        checks++; if (n >= 100) fail("no waiting request seen");
        #1 rst_n = 1'b0; #1;
        checks++; if (dmem_req || imem_en || halted) fail("outputs active during reset");
        m_x[31] = dut.u_regfile.mem[31]; m_x[1] = dut.u_regfile.mem[1];
        run(1, 3, ip-1);
        xr(3, 10); xm(0, 5);
    endtask

    // ------------------------------------------------ CSRs and trap handler ---
    task automatic t_csr(input int m);
        start_program("csr");
        li(1, 32'h1234_5678); li(2, 32'hF0F0_00FF);
        e(CSR(RW,3,MSCRATCH,1)); e(CSR(RS,4,MSCRATCH,2)); e(CSR(RC,5,MSCRATCH,1));  // back to back
        e(CSR(RS,6,MSCRATCH,0));
        e(CSR(RWI,7,MSCRATCH,21)); e(CSR(RSI,8,MSCRATCH,10)); e(CSR(RCI,9,MSCRATCH,1));
        e(CSR(RSI,10,MSCRATCH,0)); e(ADD(11,10,10));            // CSR value forwarded
        e(LUI(31,DBASE)); e(SW(1,31,0)); e(LW(12,31,0)); e(CSR(RW,0,MSCRATCH,12));   // load-use
        e(CSR(RS,13,MSCRATCH,0));
        e(ADDI(14,0,-1));
        e(CSR(RW,0,MSTATUS,0));
        e(CSR(RW,0,MIE,14));     e(CSR(RS,15,MIE,0));           // WARL fields
        e(CSR(RW,0,MIE,0));
        e(CSR(RW,0,MSTATUS,14)); e(CSR(RS,16,MSTATUS,0));
        e(CSR(RW,0,MSTATUS,0));  e(CSR(RS,17,MSTATUS,0));
        e(CSR(RW,0,MEPC,14));    e(CSR(RS,18,MEPC,0));
        e(CSR(RW,0,MCAUSE,14));  e(CSR(RS,19,MCAUSE,0));
        e(CSR(RW,0,MIP,14));     e(CSR(RS,20,MIP,0));
        e(CSR(RW,0,MTVEC,14));   e(CSR(RS,21,MTVEC,0)); e(CSR(RW,0,MTVEC,0));
        e(CSR(RW,0,'h301,0));    e(CSR(RS,22,'h301,0));
        e(ADDI(23,0,5)); e(CSR(RS,23,'hF14,0)); e(CSR(RW,24,'h343,14)); e(CSR(RS,24,'h343,0));
        e(WFI); e(EBREAK); run(m, 3, ip-1);
        xr(4, 32'h1234_5678); xr(5, 32'hF2F4_56FF); xr(6, 32'hE0C0_0087);
        xr(7, 32'hE0C0_0087); xr(8, 21); xr(9, 31); xr(10, 30); xr(11, 60); xr(13, 32'h1234_5678);
        xr(15, 32'h880); xr(16, 32'h1888); xr(17, 32'h1800); xr(18, 32'hFFFF_FFFC);
        xr(19, 32'h8000_000F); xr(20, 0); xr(21, 32'hFFFF_FFFC); xr(22, 32'h4000_0100);
        xr(23, 0); xr(24, 0);
    endtask

    // One exception with a handler that logs mcause, mepc and mstatus and
    // continues behind the faulting instruction.
    task automatic t_exc(input int m, input string name, input logic [31:0] w, input int cause);
        start_program({"handled ", name});
        e(LUI(31, DBASE)); e(ADDI(1,0,64*4)); e(CSR(RW,0,MTVEC,1)); e(ADDI(2,0,11));
        e(ADDI(4,0,2)); e(LUI(5, 32'h9000_0000)); e(CSR(RSI,0,MSTATUS,8));
        e(w);                                   // word 7
        e(ADDI(6,0,66)); e(CSR(RS,7,MSTATUS,0));
        e(CSR(RW,0,MTVEC,0)); e(EBREAK);
        ip = 64;
        e(CSR(RS,10,MCAUSE,0)); e(CSR(RS,11,MEPC,0)); e(CSR(RS,12,MSTATUS,0));
        e(ADDI(13,11,4)); e(CSR(RW,0,MEPC,13)); e(MRET);
        e(ADDI(6,0,1));                         // behind MRET: must not run
        run(m, 3, 11);
        xr(2, 11); xr(6, 66); xr(10, cause); xr(11, 28); xr(12, 32'h1880); xr(7, 32'h1888);
    endtask

    // Interrupt raised at cycle k of a program with every kind of instruction.
    // The handler counts its calls and clears the line with a store right
    // before MRET, so a request that is seen again after MRET is an error.
    task automatic t_irq(input int m, input int k, input logic [1:0] which);
        start_program($sformatf("irq %b at cycle %0d", which, k));
        e(LUI(31, DBASE)); e(ADDI(1,0,128*4)); e(CSR(RW,0,MTVEC,1)); e(SW(0,31,0));
        e(LUI(2,32'h1000)); e(ADDI(2,2,-2048+128)); e(CSR(RW,0,MIE,2)); e(ADDI(3,0,0)); e(ADDI(5,0,3));
        e(CSR(RSI,0,MSTATUS,8));
        e(LW(4,31,0)); e(ADD(4,4,5)); e(SW(4,31,4)); e(ADDI(3,3,1));            // loop, word 10
        e(CSR(RCI,0,MSTATUS,8)); e(CSR(RW,0,MSCRATCH,3)); e(CSR(RSI,0,MSTATUS,8));
        e(JAL(6,8)); e(ADDI(3,0,99)); e(LW(7,31,4)); e(BR(1,3,5,-40));
        for (int j = 0; j < 80; j++) e(ADDI(8,0,j));
        e(WFI);
        e(CSR(RCI,0,MSTATUS,8)); e(CSR(RW,0,MTVEC,0)); e(EBREAK);
        t_ebreak = ip - 1;
        ip = 128;
        e(SW(9,31,'h100)); e(SW(10,31,'h104));
        e(LW(9,31,0)); e(ADDI(9,9,1)); e(SW(9,31,0));
        e(CSR(RS,10,MCAUSE,0)); e(SW(10,31,'h108)); e(BR(4,10,0,8)); e(EBREAK);
        e(I(7,10,10,4)); e(I(5,10,10,2)); e(ADDI(10,10,1));         // cause 7 -> 2, 11 -> 1
        e(I(4,10,10,3));                                            //       7 -> 1, 11 -> 2
        e(ADDI(9,31,'h400)); e(LD(4,0,9,0));
        e(SW(10,9,0)); e(LW(10,31,'h104)); e(LW(9,31,'h100)); e(MRET);
        irq_at = k;  irq_which = which;
        run(m, 3, t_ebreak);
        irq_at = -1;
        xr(3, 3); xr(8, 79);
        check32("handler calls", dmem[0], which == 3 ? 2 : 1);
        check32("last cause", dmem[66], which == 2 ? 32'h8000_000B : 32'h8000_0007);
    endtask
    int t_ebreak;

    task automatic t_irq_sweep;
        for (int k = 2; k < 90; k++) t_irq(0, k, 2'(k % 3 + 1));
        for (int k = 2; k < 130; k++) t_irq(1, k, 2'((k + 1) % 3 + 1));
        for (int k = 2; k < 90; k++) t_irq(2, k, 2'(k % 3 + 1));
    endtask

    // Masked requests, a request that waits for MIE, entry and return cost.
    task automatic t_irq_misc;
        start_program("irq masked");
        e(LUI(31,DBASE)); e(ADDI(1,0,64*4)); e(CSR(RW,0,MTVEC,1)); e(ADDI(5,0,0));
        e(CSR(RSI,0,MSTATUS,8));                                    // MIE on, mie = 0
        for (int j = 0; j < 12; j++) e(NOP);
        e(CSR(RS,6,MIP,0));
        e(CSR(RCI,0,MSTATUS,8)); e(ADDI(2,0,128)); e(CSR(RW,0,MIE,2)); // mie on, MIE off
        e(NOP); e(NOP); e(ADDI(5,0,1));
        e(CSR(RSI,0,MSTATUS,8));                                    // taken before the next one
        e(ADDI(5,5,10));                                            // word 25
        e(CSR(RW,0,MTVEC,0)); e(EBREAK);
        ip = 64; e(ADDI(7,5,0)); e(CSR(RS,8,MEPC,0)); e(CSR(RCI,9,MSTATUS,0)); e(ADDI(10,0,128));
                 e(CSR(RC,0,MIE,10)); e(MRET);
        irq_at = 5;  irq_which = 2'b01;
        run(0, 3, 27);
        irq_at = -1;
        check32("interrupts taken", 32'(n_irq), 1);
        xr(6, 128); xr(7, 1); xr(5, 11); xr(8, 25*4); xr(9, 32'h1880);
        check32("empty EX cycles before the handler", 32'(handler_cycle - trap_cycle - 1), 3);
        // without a handler an interrupt halts the core
        start_program("irq, mtvec = 0");
        e(ADDI(2,0,128)); e(CSR(RW,0,MIE,2)); e(CSR(RSI,0,MSTATUS,8)); e(JAL(0,0));
        irq_at = 40;  tests++;  wait_mode = 0;
        reset_and_init();
        for (int n = 0; n < 60; n++) @(negedge clk);
        irq_at = -1;
        check32("halted on interrupt", {31'b0, halted}, 1);
        check32("trap_pc", trap_pc, 12);  check32("trap_cause", {28'b0, trap_cause}, 7);
    endtask

    task automatic t_handler(input int m);
        t_csr(m);
        t_exc(m, "ecall", ECALL, 11);              t_exc(m, "ebreak", EBREAK, 3);
        t_exc(m, "illegal", 32'hFFFF_FFFF, 2);     t_exc(m, "illegal branch", BR(2,0,0,8), 2);
        t_exc(m, "illegal csr", CSR(RW,2,'hF14,1), 2);
        t_exc(m, "misaligned lw", LW(2,31,2), 4);  t_exc(m, "misaligned sh", ST(1,1,31,3), 6);
        t_exc(m, "misaligned jalr", JALR(2,4,0), 0);
        t_exc(m, "bus error load", LW(2,5,0), 5);  t_exc(m, "bus error store", SW(1,5,0), 7);
        // bus error while a CSR write, an MRET or a load-use pair is behind it
        start_program("bus error kills csrw");
        e(LUI(5, 32'h9000_0000)); e(CSR(RWI,0,MSCRATCH,7)); e(ADDI(1,0,64*4)); e(CSR(RW,0,MTVEC,1));
        e(LW(2,5,0)); e(CSR(RWI,0,MSCRATCH,9));
        e(LUI(31,DBASE)); e(SW(2,5,0)); e(LW(3,31,0)); e(ADD(4,3,3));
        e(SW(2,5,0)); e(MRET);
        e(CSR(RW,0,MTVEC,0)); e(EBREAK);
        ip = 64;
        e(CSR(RS,8,MSCRATCH,0)); e(CSR(RS,9,MEPC,0)); e(ADDI(9,9,4)); e(CSR(RW,0,MEPC,9));
        e(BR(1,8,10,8)); e(ADDI(9,9,4)); e(CSR(RW,0,MEPC,9)); e(ADDI(11,11,1)); e(MRET);
        imem[4+7] = NOP;
        run(m, 3, 13);
    endtask

    // ---------------------------------------------------- random programs ---
    int   kind [0:IWORDS-1];        // 0 plain, 1 branch, 2 jal, 3 auipc, 4 jalr, 5..8 loop
    int   arg  [0:IWORDS-1];

    function automatic int rnd(input int lo, hi);
        rnd = lo + int'($urandom_range(hi - lo, 0));
    endfunction
    function automatic int rreg();          // small pool: many hazards; x0 included
        rreg = (rnd(0,9) == 0) ? rnd(9,27) : rnd(0,8);
    endfunction

    // No random writes to mtvec. mepc is safe because the handler is atomic.
    logic rand_traps = 1'b0;
    function automatic logic [31:0] rcsr();
        int f3, a;
        f3 = rnd(1,6); if (f3 >= 4) f3 = f3 + 1;
        case (rnd(0, 9))
            0, 1, 2: a = MSCRATCH;
            3:       a = MEPC;
            4:       a = MCAUSE;
            5:       a = MIP;
            6, 7:    begin a = MSTATUS; if (rnd(0,3) != 0) return CSR(rnd(0,2) == 0 ? RCI : RSI, rreg(), a, 8); end
            8:       a = MIE;
            default: a = 'h301;
        endcase
        if (a == MIE) return CSR(RW, rreg(), a, 27);        // x27 = all enabled, mostly
        rcsr = CSR(f3, rreg(), a, rreg());
    endfunction

    function automatic logic [31:0] rplain();
        int f3, sz, imm;
        case (rnd(0, rand_traps ? 13 : 11))
            12: rplain = rcsr();
            13: case (rnd(0, 6))                // exceptions: the handler skips them
                    0:       rplain = ECALL;
                    1:       rplain = 32'h0000_0000;
                    2:       rplain = LW(rreg(), 31, 4*rnd(0,15) + 2);
                    3:       rplain = ST(1, rreg(), 30, 2*rnd(0,15) + 1);
                    4:       rplain = LW(rreg(), 0, 64);
                    5:       rplain = SW(rreg(), 0, 64);
                    default: rplain = JAL(rreg(), 10);
                endcase
            0, 1, 2: begin
                f3 = rnd(0,7);
                rplain = R(((f3 == 0 || f3 == 5) && rnd(0,1) == 1) ? 32 : 0, f3, rreg(), rreg(), rreg());
            end
            3, 4, 5: begin
                f3 = rnd(0,7);
                imm = (f3 == 1) ? rnd(0,31) : (f3 == 5) ? rnd(0,31) + 1024*rnd(0,1) : rnd(-2048,2047);
                rplain = I(f3, rreg(), rreg(), imm);
            end
            6, 7, 8: begin                  // loads from a 64-byte window
                f3 = rnd(0,4); if (f3 >= 3) f3 = f3 + 1;
                sz = f3 % 4;
                rplain = LD(f3, rreg(), rnd(30,31), (rnd(0,63) >> sz) << sz);
            end
            9, 10: begin
                sz = rnd(0,2);
                rplain = ST(sz, rreg(), rnd(30,31), (rnd(0,63) >> sz) << sz);
            end
            default:
                case (rnd(0,2))
                    0:       rplain = LUI(rreg(), $urandom);
                    1:       rplain = AUIPC(rreg(), $urandom);
                    default: rplain = 32'h0FF0_000F;
                endcase
        endcase
    endfunction

    // x28 jalr base, x29 loop counter, x30/x31 data pointers: never random rd.
    task automatic t_random(input int seed, input int m, input logic traps);
        int n, i, t, f3, cause, dummy;
        dummy = int'($urandom(seed));
        start_program($sformatf("random seed %0d%s", seed, traps ? " with traps" : ""));
        rand_traps = traps;
        n = rnd(60, 300);
        for (i = 0; i < IWORDS; i++) begin kind[i] = 0; arg[i] = 0; end
        i = traps ? 13 : 6;
        while (i < n) begin
            t = rnd(0, 19);
            if (t < 4)       begin kind[i] = 1; i++; end
            else if (t == 4) begin kind[i] = 2; i++; end
            else if (t == 5) begin kind[i] = 3; kind[i+1] = 4; i += 2; end
            else if (t == 6) begin          // li x29; body; addi x29,-1; blt x0,x29,body
                int len;
                len = rnd(1, 6);
                kind[i] = 5;
                kind[i+len+1] = 6;
                kind[i+len+2] = 7; arg[i+len+2] = -4*(len+1);
                i += len + 3;
            end else i++;
        end
        n = i;
        // Encode
        e(LUI(31, DBASE)); e(ADDI(30, 31, 32)); e(ADDI(29,0,0));
        e(ADDI(28,0,0)); e(LUI(1, $urandom)); e(ADDI(2,0,rnd(-2048,2047)));
        if (traps) begin                    // handler behind the program
            li(3, 4*(n+12)); e(CSR(RW,0,MTVEC,3));
            li(27, 32'h880); e(CSR(RW,0,MIE,27));
            e(CSR(RSI,0,MSTATUS,8));
        end
        while (ip < n) begin
            t = ip + rnd(1, 6);
            if (t > n) t = n;
            if (kind[t] == 4) t = t - 1;            // never enter at the jalr of a pair
            if (t <= ip) t = ip + 1;
            case (kind[ip])
                1: begin f3 = rnd(0,5); if (f3 >= 2) f3 += 2; e(BR(f3, rreg(), rreg(), 4*(t-ip))); end
                2: e(JAL(rreg(), 4*(t-ip)));
                3: e(AUIPC(28, 0));
                4: e(JALR(rnd(0,3) == 0 ? 28 : rreg(), 28, 4*(t-ip+1) + rnd(0,1)));
                5: e(ADDI(29, 0, rnd(1,4)));
                6: e(ADDI(29, 29, -1));
                7: e(BR(4, 0, 29, arg[ip]));
                default: e(rplain());
            endcase
        end
        if (traps) begin e(CSR(RCI,0,MSTATUS,8)); e(CSR(RW,0,MTVEC,0)); n += 2; end
        case (rnd(0, 7))
            0:       begin e(ECALL);        cause = 11; end
            1:       begin e(32'hFFFF_FFFF); cause = 2;  end
            2:       begin e(LW(1,31,2));   cause = 4;  end
            3:       begin e(ST(1,1,31,1)); cause = 6;  end
            4:       begin e(LW(1,0,64));   cause = 5;  end
            5:       begin e(SW(1,0,64));   cause = 7;  end
            6:       begin e(JAL(1,10));    cause = 0;  end
            default: begin e(EBREAK);       cause = 3;  end
        endcase
        for (i = 0; i < 4; i++) e(SW(31,31,4*i));   // must never execute
        if (traps) begin
            ip = n + 10;
            e(CSR(RW,5,MSCRATCH,5));        // swap, log mcause
            e(CSR(RS,5,MCAUSE,0)); e(SW(5,31,'h200));
            e(BR(4,5,0,16));                // exception: return behind it
            e(CSR(RS,5,MEPC,0)); e(ADDI(5,5,4)); e(CSR(RW,0,MEPC,5));
            e(CSR(RW,5,MSCRATCH,5)); e(MRET);
        end
        irq_random = traps;
        run(m, cause, n);
        irq_random = 1'b0;  rand_traps = 1'b0;
    endtask

    // -------------------------------------------------------------- main ---
    task automatic need(input string what, input int n);
        checks++;
        if (n == 0) fail({"coverage hole: ", what});
    endtask

    int seeds = 200, seed0 = 1, dumpfd;
    initial begin
        if ($value$plusargs("SEEDS=%d", seeds)) ;
        if ($value$plusargs("SEED=%d", seed0)) ;
        if ($test$plusargs("DUMP")) begin
            $dumpfile("tb_rv32i_core.vcd"); $dumpvars(0, tb_rv32i_core);
        end
        for (int k = 0; k < 32; k++) m_x[k] = 0;
        for (int k = 0; k < 48; k++) cov[k] = 0;

        for (int m = 0; m < 3; m++) begin
            t_alu(m); t_upper_x0(m); t_branches(m); t_jumps(m); t_memory(m);
            t_forwarding(m); t_load_use(m); t_flush(m); t_loop(m); t_traps(m);
            t_handler(m);
        end
        t_far();
        t_timing();
        t_reset();
        t_irq_sweep();
        t_irq_misc();
        $display("directed: %0d programs, %0d checks, %0d errors", tests, checks, errors);

        for (int s = 0; s < seeds; s++)
            for (int m = 0; m < 3; m++) begin
                t_random(seed0 + s, m, 1'b0);
                t_random(seed0 + s, m, 1'b1);
            end

        tname = "coverage";
        for (int k = 0; k < 48; k++) need($sformatf("instruction class %0d", k), cov[k]);
        need("EX/MEM -> branch rs1", ev_fwd_mem_a);  need("EX/MEM -> branch rs2", ev_fwd_mem_b);
        need("MEM/WB -> branch rs1", ev_fwd_wb_a);   need("MEM/WB -> store data", ev_fwd_wb_b);
        need("double match", ev_both);               need("load-use", ev_loaduse);
        need("redirect", ev_redirect);               need("bus wait", ev_wait);
        need("wait with WB forward", ev_wait_fwd_wb); need("wait with redirect in EX", ev_wait_redirect);
        need("back-to-back transfers", ev_back2back);
        need("handled exception", ev_exc);            need("external interrupt", ev_irq_ext);
        need("interrupted jump", ev_irq_taken);       need("interrupted load", ev_irq_load);
        need("interrupted store", ev_irq_store);      need("interrupted CSR write", ev_irq_csr);
        need("interrupt during bus wait", ev_irq_stall);
        need("interrupt over exception", ev_irq_exc); need("bus error over interrupt", ev_irq_fault);
        need("interrupted load-use", ev_irq_loaduse); need("interrupt right after MRET", ev_irq_after_mret);
        $display("traps: %0d exceptions, %0d interrupts (jump %0d, load %0d, store %0d, CSR %0d, over exception %0d, after MRET %0d)",
                 ev_exc, ev_irq, ev_irq_taken, ev_irq_load, ev_irq_store, ev_irq_csr, ev_irq_exc, ev_irq_after_mret);
        $display("events: load-use %0d, redirect %0d, wait cycles %0d, wait+WB-fwd %0d, wait+redirect %0d",
                 ev_loaduse, ev_redirect, ev_wait, ev_wait_fwd_wb, ev_wait_redirect);
        $display("total: %0d programs, %0d instructions retired, %0d checks, %0d errors",
                 tests, total_retired, checks, errors);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL");
        $finish;
    end
endmodule
