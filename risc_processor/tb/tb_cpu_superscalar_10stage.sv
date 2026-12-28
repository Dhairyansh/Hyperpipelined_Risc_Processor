`timescale 1ns/1ps
// ============================================================================
// Self-checking testbench for cpu_superscalar_10stage
//
//   Questa:  do run_questa.do                 (from the sim folder)
//   Icarus:  sim/run_icarus.sh
//   Options: +trace to print the Fibonacci pipeline activity,
//            +vcd to dump cpu.vcd
//
// Every program is also run on a simple reference model that executes one
// instruction at a time. After HALT the registers, memory, retired count and
// cycle count of the CPU must all match the reference.
//
// Cycle model:  cycles = packets + stalls + splits + 7*taken + 10
// ============================================================================
module tb_cpu_superscalar_10stage;

    localparam [3:0] ADD=4'h0, SUB=4'h1, AND=4'h2, OR=4'h3, XOR=4'h4, ADDI=4'h5,
                     BEQ=4'h6, BNE=4'h7, BLT=4'h8, JMP=4'h9, HALT=4'hA,
                     LD=4'hD, ST=4'hE;
    localparam [15:0] NOP = 16'hF000;
    localparam FLUSH_PENALTY = 7;
    localparam N_FIB = 25;              // F(24) = 46368 is the last to fit 16 bits
    localparam N_RANDOM = 300;

    reg clk = 0, reset = 1;
    always #5 clk = ~clk;
    cpu_superscalar_10stage dut (
        .clk(clk), .reset(reset),
        .prog_we(1'b0), .prog_addr(8'd0), .prog_data(32'd0),   // programs are written directly
        .dbg_addr(8'd0), .dbg_data(), .cpu_halted());

    integer errors = 0, checks = 0;

    // ---------------- Tiny assembler ----------------
    function [15:0] R(input [3:0] op, input [2:0] rd, rs1, rs2);    // rd = rs1 op rs2
        R = {op, rd, rs1, rs2, 3'b000};
    endfunction
    function [15:0] I(input [3:0] op, input [2:0] rd, rs1, input integer imm);
        I = {op, rd, rs1, imm[5:0]};    // ADDI, LD, ST, BEQ, BNE, BLT
    endfunction
    function [15:0] J(input integer addr);
        J = {JMP, 4'b0, addr[7:0]};
    endfunction
    localparam [15:0] HLT = {HALT, 12'b0};

    integer p;                          // next packet address
    reg [15:0] m_mem [0:255];           // reference model's data memory
    task clear_prog;
        integer k;
        begin
            for (k = 0; k < 256; k = k + 1) begin
                dut.u_imem.lane0[k] = NOP; dut.u_imem.lane1[k] = NOP;
                dut.u_dmem.mem[k]  = 0;   m_mem[k] = 0;
            end
            p = 0;
        end
    endtask
    task pkt(input [15:0] a, input [15:0] b);
        begin dut.u_imem.lane0[p] = a; dut.u_imem.lane1[p] = b; p = p + 1; end
    endtask

    // ---------------- Reference model ----------------
    reg [15:0] m_reg [0:7];
    integer m_packets, m_retired, m_stalls, m_splits, m_branches, m_taken, m_cycles;

    function reads(input [15:0] x, input [2:0] r);      // does x read register r?
        reg [3:0] op;
        begin
            op = x[15:12];
            reads = (r != 0) && (
                ((op <= BLT || op == LD || op == ST) && x[8:6]  == r) ||
                ((op <= XOR)                         && x[5:3]  == r) ||
                ((op == ST || op == BEQ || op == BNE || op == BLT) && x[11:9] == r));
        end
    endfunction
    function writes(input [15:0] x);
        writes = (x[15:12] <= ADDI) || (x[15:12] == LD);
    endfunction

    task run_model;
        reg [7:0]  mpc, npc;
        reg [15:0] x [0:1];
        reg [15:0] a, b, d, ea;
        reg [7:0]  loads, loads_now;    // registers loaded by the previous/this group
        reg        stop, leave, split;
        integer    l;
        begin
            for (l = 0; l < 8; l = l + 1) m_reg[l] = 0;
            m_packets = 0; m_retired = 0; m_stalls = 0; m_splits = 0;
            m_branches = 0; m_taken = 0; mpc = 0; stop = 0; loads = 0;
            while (!stop && m_packets < 20000) begin
                x[0] = dut.u_imem.lane0[mpc]; x[1] = dut.u_imem.lane1[mpc];
                npc = mpc + 1; leave = 0; loads_now = 0;
                m_packets = m_packets + 1;
                split = x[0] != NOP && x[1] != NOP &&
                        ((writes(x[0]) && reads(x[1], x[0][11:9])) ||
                         (x[0][15:12] == ST && x[1][15:12] == LD));
                // One-cycle load-use stall for the first issue group
                if (load_use(x[0], loads) || (!split && load_use(x[1], loads)))
                    m_stalls = m_stalls + 1;
                for (l = 0; l < 2; l = l + 1) begin
                    if (l == 1 && split) begin
                        m_splits = m_splits + 1;
                        if (load_use(x[1], loads_now)) m_stalls = m_stalls + 1;
                        loads_now = 0;
                    end
                    if (x[l] != NOP && !leave) begin
                        a = m_reg[x[l][8:6]]; b = m_reg[x[l][5:3]]; d = m_reg[x[l][11:9]];
                        ea = a + {{10{x[l][5]}}, x[l][5:0]};
                        m_retired = m_retired + 1;
                        case (x[l][15:12])
                            ADD:  m_reg[x[l][11:9]] = a + b;
                            SUB:  m_reg[x[l][11:9]] = a - b;
                            AND:  m_reg[x[l][11:9]] = a & b;
                            OR:   m_reg[x[l][11:9]] = a | b;
                            XOR:  m_reg[x[l][11:9]] = a ^ b;
                            ADDI: m_reg[x[l][11:9]] = ea;
                            LD:   begin m_reg[x[l][11:9]] = m_mem[ea[7:0]];
                                        loads_now[x[l][11:9]] = 1; end
                            ST:   m_mem[ea[7:0]] = d;
                            BEQ:  leave = (d == a);
                            BNE:  leave = (d != a);
                            BLT:  leave = ($signed(d) < $signed(a));
                            JMP:  leave = 1;
                            HALT: begin stop = 1; leave = 1; end
                            default: ;
                        endcase
                        m_reg[0] = 0;
                        if (x[l][15:12] >= BEQ && x[l][15:12] <= JMP) begin
                            m_branches = m_branches + 1;
                            if (leave) begin
                                m_taken = m_taken + 1;
                                npc = (x[l][15:12] == JMP) ? x[l][7:0]
                                                           : mpc + {{2{x[l][5]}}, x[l][5:0]};
                            end
                        end
                    end
                end
                // After a taken branch the refill gap hides any load-use hazard
                loads = leave ? 8'b0 : loads_now;
                mpc = npc;
            end
            m_cycles = m_packets + m_stalls + m_splits + FLUSH_PENALTY*m_taken + 10;
        end
    endtask
    function load_use(input [15:0] x, input [7:0] ld);
        integer r;
        begin
            load_use = 0;
            for (r = 1; r < 8; r = r + 1)
                if (ld[r] && reads(x, r[2:0])) load_use = 1;
        end
    endfunction

    // ---------------- Run + compare ----------------
    task expect_eq(input string what, input integer got, input integer want);
        begin
            checks = checks + 1;
            if (got !== want) begin
                errors = errors + 1;
                if (errors <= 20) $display("  FAIL %0s: got %0d, expected %0d", what, got, want);
            end
        end
    endtask
    task run;
        integer k, guard;
        begin
            run_model;
            @(negedge clk) reset = 1;
            repeat (2) @(negedge clk);
            reset = 0; guard = 0;
            while (dut.cpu_halted !== 1'b1 && guard < 200000) begin
                @(negedge clk) guard = guard + 1;
            end
            expect_eq("halted", dut.cpu_halted, 1);
            repeat (3) @(negedge clk);      // nothing may change after HALT
            for (k = 0; k < 8;   k = k + 1) expect_eq("register", dut.u_regfile.regs[k], m_reg[k]);
            for (k = 0; k < 256; k = k + 1) expect_eq("memory",   dut.u_dmem.mem[k],      m_mem[k]);
            expect_eq("retired",  dut.u_counters.retired_count, m_retired);
            expect_eq("stalls",   dut.u_counters.stall_count,   m_stalls);
            expect_eq("splits",   dut.u_counters.split_count,   m_splits);
            expect_eq("branches", dut.u_counters.branch_count,  m_branches);
            expect_eq("flushes",  dut.u_counters.flush_count,   m_taken);
            expect_eq("cycles",   dut.u_counters.cycle_count,   m_cycles);
        end
    endtask
    task report(input string name);
        $display("%-30s %6d %6d %6d %6d %6d %6d %7.3f %7.3f", name, dut.u_counters.cycle_count,
                 dut.u_counters.retired_count, dut.u_counters.stall_count, dut.u_counters.split_count,
                 dut.u_counters.branch_count, dut.u_counters.flush_count, dut.u_counters.CPI, dut.u_counters.IPC);
    endtask
    task header;
        begin
            $display("%-30s %6s %6s %6s %6s %6s %6s %7s %7s", "program", "cycles",
                     "instr", "stalls", "splits", "branch", "taken", "CPI", "IPC");
        end
    endtask

    // ---------------- Directed: cost of each event ----------------
    // Each case is the same 8-packet program with one packet varied.
    integer base;
    task cost_case(input integer which);
        begin
            clear_prog;
            pkt(I(ADDI,1,0,5), I(ADDI,2,0,5));
            pkt(I(ADDI,3,0,-1), NOP);
            repeat (3) pkt(NOP, NOP);
            case (which)                                    // packet 5; +1 = next packet
                0: pkt(NOP, NOP);
                1: pkt(I(BNE,1,2,1), NOP);                  // not taken
                2: pkt(I(BEQ,1,2,1), NOP);                  // taken
                3: pkt(I(BLT,3,1,1), NOP);                  // taken: -1 < 5, signed
                4: pkt(J(6), NOP);
                5: pkt(I(BEQ,1,2,1), I(ADDI,6,0,9));        // lane 1 must be squashed
                6: pkt(I(ADDI,6,0,9), I(BEQ,1,2,1));        // lane 0 must survive
                7: pkt(I(ADDI,4,0,5), I(BEQ,4,1,1));        // split + taken
                8: begin p = 4; pkt(I(LD,4,0,0), NOP);      // load -> branch
                         pkt(I(BEQ,4,0,1), NOP); end
            endcase
            pkt(NOP, NOP);
            pkt(HLT, I(ADDI,7,0,1));                        // lane 1 after HALT: squashed
            pkt(I(ADDI,7,0,2), I(ST,1,0,9));                // must never execute
            run;
            if (which == 0) base = dut.u_counters.cycle_count;
            expect_eq("squash r7", dut.u_regfile.regs[7], 0);
            if (which == 5) expect_eq("squash lane 1", dut.u_regfile.regs[6], 0);
            if (which == 6) expect_eq("keep lane 0",   dut.u_regfile.regs[6], 9);
        end
    endtask
    task show_cost(input integer which, input string name, input integer want);
        begin
            cost_case(which);
            $display("  %-46s +%0d cycles", name, dut.u_counters.cycle_count - base);
            expect_eq("cost", dut.u_counters.cycle_count - base, want);
        end
    endtask

    // ---------------- Fibonacci: dmem[i] = F(i) ----------------
    task check_fib(input integer n);
        integer k, a, b, t;
        begin
            a = 0; b = 1;
            for (k = 0; k < n; k = k + 1) begin
                expect_eq("fibonacci", dut.u_dmem.mem[k], a);
                t = a + b; a = b; b = t;
            end
        end
    endtask
    // Version 1: keeps the last two terms in registers
    task load_fib_regs(input integer n);
        begin
            clear_prog;
            pkt(I(ADDI,1,0,0), I(ADDI,2,0,1));      // r1 = F(0), r2 = F(1)
            pkt(I(ADDI,3,0,0), I(ADDI,4,0,n));      // r3 = i,    r4 = n
            pkt(I(ST,1,3,0),   R(ADD,5,1,2));       // loop: mem[i] = r1 ; r5 = r1 + r2
            pkt(R(ADD,1,2,0),  I(ADDI,3,3,1));      //       r1 = r2     ; i++
            pkt(R(ADD,2,5,0),  I(BNE,3,4,-2));      //       r2 = r5     ; if (i != n) loop
            pkt(HLT, NOP);
        end
    endtask
    // Version 2: reads the last two terms back from memory (stalls and splits too)
    task load_fib_mem(input integer n);
        begin
            clear_prog;
            pkt(I(ADDI,2,0,1), I(ADDI,4,0,n-2));
            pkt(I(ST,0,0,0),   I(ST,2,0,1));        // mem[0] = 0 ; mem[1] = 1
            pkt(I(LD,1,3,0),   I(LD,2,3,1));        // loop: r1 = mem[i] ; r2 = mem[i+1]
            pkt(R(ADD,5,1,2),  I(ST,5,3,2));        //       mem[i+2] = r1 + r2
            pkt(I(ADDI,3,3,1), I(BNE,3,4,-2));      //       i++ ; if (i != n-2) loop
            pkt(HLT, NOP);
        end
    endtask

    // ---------------- Random programs ----------------
    integer seed = 32'h1234;
    function integer rnd(input integer n);
        rnd = $unsigned($random(seed)) % n;
    endfunction
    function [15:0] rand_inst(input integer at);    // body is packets 2..25
        integer k, fwd; reg [2:0] rd, a, b;
        begin
            k = rnd(100); rd = rnd(7); a = rnd(7); b = rnd(7);  // r7 = loop counter
            fwd = 1 + rnd(26 - at);                 // forward target, at most packet 26
            if      (k < 30) rand_inst = R(rnd(5), rd, a, b);
            else if (k < 42) rand_inst = I(ADDI, rd, a, rnd(64));
            else if (k < 60) rand_inst = I(LD, rd, a, rnd(64));
            else if (k < 73) rand_inst = I(ST, rd, a, rnd(64));
            else if (k < 85) rand_inst = I(BEQ + rnd(3), rd, a, fwd);
            else if (k < 87) rand_inst = J(at + fwd);
            else if (k < 88) rand_inst = HLT;
            else             rand_inst = NOP;
        end
    endfunction
    task load_random;
        begin
            clear_prog;
            pkt(I(ADDI,7,0,1+rnd(6)), I(ADDI,1,0,rnd(64)));
            pkt(I(ADDI,2,0,rnd(64)),  I(ADDI,3,0,rnd(64)));
            while (p < 26) pkt(rand_inst(p), rand_inst(p));
            pkt(I(ADDI,7,7,-1), I(BNE,7,0,-24));    // outer loop back to packet 2
            pkt(HLT, NOP);
        end
    endtask

    // ---------------- Main ----------------
    integer n, tot_taken, tot_br, tot_st, tot_sp;
    reg trace = 0;
    always @(negedge clk) if (trace && !reset && !dut.cpu_halted)
        $display("cyc %3d pc %3d | EX %b %h %h%s%s", dut.u_counters.cycle_count, dut.pc, dut.ex_valid,
                 dut.ex[0].inst, dut.ex[1].inst, dut.stall ? " STALL" : "",
                 (dut.if1_valid == 0 && dut.iss_valid == 0 && dut.ex_valid != 0) ? " FLUSH" : "");

    initial begin
        if ($test$plusargs("vcd")) begin $dumpfile("cpu.vcd"); $dumpvars(0, dut); end

        $display("\n== Cost of each event (against the same program with a NOP) ==");
        cost_case(0);
        show_cost(1, "branch not taken",                       0);
        show_cost(2, "BEQ taken",                              7);
        show_cost(3, "BLT taken (signed)",                     7);
        show_cost(4, "JMP",                                    7);
        show_cost(5, "taken in lane 0, lane 1 squashed",       7);
        show_cost(6, "taken in lane 1, lane 0 kept",           7);
        show_cost(7, "taken, needs lane 0 result (split)",     8);
        show_cost(8, "taken, needs previous load (stall)",     8);

        $display("\n== Fibonacci, %0d terms ==", N_FIB);
        header;
        load_fib_regs(N_FIB); trace = $test$plusargs("trace"); run; trace = 0;
        check_fib(N_FIB); report("fib, registers");
        load_fib_mem(N_FIB);  run; check_fib(N_FIB); report("fib, through memory");
        $write("dmem:");
        for (n = 0; n < N_FIB; n = n + 1) $write(" %0d", dut.u_dmem.mem[n]);
        $display("");

        $display("\n== %0d random programs against the reference model ==", N_RANDOM);
        tot_taken = 0; tot_br = 0; tot_st = 0; tot_sp = 0;
        for (n = 0; n < N_RANDOM; n = n + 1) begin
            load_random; run;
            tot_br = tot_br + m_branches; tot_taken = tot_taken + m_taken;
            tot_st = tot_st + m_stalls;   tot_sp = tot_sp + m_splits;
        end
        $display("covered: %0d branches (%0d taken), %0d stalls, %0d splits",
                 tot_br, tot_taken, tot_st, tot_sp);

        $display("\n%0s: %0d checks, %0d errors\n", errors ? "FAILED" : "PASSED", checks, errors);
        $finish;
    end
endmodule
