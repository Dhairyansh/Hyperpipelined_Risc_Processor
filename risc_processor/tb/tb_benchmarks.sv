`timescale 1ns/1ps
// ============================================================================
// Benchmark suite for cpu_superscalar_10stage
//
//   Questa:  do run_questa.do tb_benchmarks   (from the sim folder)
//   Icarus:  sim/run_icarus.sh
//   Options: +seed=N for different data, +vcd to dump bench.vcd
//
//   1 ALU peak     independent ALU operations   -> best possible IPC
//   2 Fibonacci    serial dependency chain      -> forwarding
//   3 Vector add   c[i] = a[i] + b[i]           -> dual load, lane pairing
//   4 Prefix sum   dependent pairs, unscheduled -> splits and load-use stalls
//   5 Linked list  pointer chasing              -> load-use stall on every node
//   6 Bubble sort  signed compare and swap      -> data-dependent branches, memory
//   7 GCD          repeated subtraction         -> irregular, very frequent branches
//
// The testbench works out every expected answer itself. It also checks that
// all cycles are accounted for:
//   cycles = issue cycles + stalls + 7*taken + 10
// where issue cycles are counted here by watching EX, not taken from the CPU.
// ============================================================================
module tb_benchmarks;

    localparam [3:0] ADD=4'h0, SUB=4'h1, ADDI=4'h5, BEQ=4'h6, BNE=4'h7, BLT=4'h8,
                     JMP=4'h9, LD=4'hD, ST=4'hE;
    localparam [15:0] NOP = 16'hF000, HLT = 16'hA000;
    localparam FLUSH_PENALTY = 7, PIPE_FILL = 10, NUM_BENCH = 7;

    localparam N_ALU = 200, N_FIB = 25, N_VEC = 32, N_PRE = 30,
               N_LIST = 24, N_SORT = 16, N_GCD = 8;

    reg clk = 0, reset = 1;
    always #5 clk = ~clk;
    cpu_superscalar_10stage dut (
        .clk(clk), .reset(reset),
        .prog_we(1'b0), .prog_addr(8'd0), .prog_data(32'd0),   // programs are written directly
        .dbg_addr(8'd0), .dbg_data(), .cpu_halted());

    integer errors = 0, seed = 1, p, i, j, t;
    integer issue_cycles;
    integer tot_cyc = 0, tot_ins = 0, tot_st = 0, tot_sp = 0, tot_br = 0, tot_tk = 0;
    real    log_ipc = 0.0;
    reg [15:0] want [0:255];            // expected memory image

    // Issue cycles: cycles in which at least one instruction is in EX
    always @(negedge clk)
        if (reset) issue_cycles = 0;
        else if (dut.ex_valid != 2'b00) issue_cycles = issue_cycles + 1;

    // ---------------- Tiny assembler ----------------
    function [15:0] R(input [3:0] op, input [2:0] rd, rs1, rs2);
        R = {op, rd, rs1, rs2, 3'b000};
    endfunction
    function [15:0] I(input [3:0] op, input [2:0] rd, rs1, input integer imm);
        I = {op, rd, rs1, imm[5:0]};
    endfunction
    function [15:0] J(input integer addr);
        J = {JMP, 4'b0, addr[7:0]};
    endfunction
    function integer rnd(input integer n);          // 0 .. n-1
        rnd = $unsigned($random(seed)) % n;
    endfunction

    task pkt(input [15:0] lane0, input [15:0] lane1);
        begin dut.u_imem.lane0[p] = lane0; dut.u_imem.lane1[p] = lane1; p = p + 1; end
    endtask
    task clear;
        integer k;
        begin
            p = 0;
            for (k = 0; k < 256; k = k + 1) begin
                dut.u_imem.lane0[k] = NOP; dut.u_imem.lane1[k] = NOP; dut.u_dmem.mem[k] = 0; want[k] = 0;
            end
        end
    endtask
    task data(input integer addr, input integer value);  // initial data
        begin dut.u_dmem.mem[addr] = value[15:0]; want[addr] = value[15:0]; end
    endtask

    // ---------------- Run, check, report ----------------
    task check(input string what, input integer idx, input integer got, input integer exp);
        if (got !== exp) begin
            errors = errors + 1;
            if (errors <= 20)
                $display("    FAIL %0s[%0d]: got %0d, expected %0d", what, idx, got, exp);
        end
    endtask

    task run(input string name);
        integer k, guard, errors_in;
        begin
            errors_in = errors;
            @(negedge clk) reset = 1;
            repeat (2) @(negedge clk);
            #1 reset = 0; guard = 0;
            while (dut.cpu_halted !== 1'b1 && guard < 50000) begin
                @(negedge clk) guard = guard + 1;
            end
            #1;
            check("halted", 0, dut.cpu_halted, 1);
            for (k = 0; k < 256; k = k + 1) check("mem", k, dut.u_dmem.mem[k], want[k]);
            check("cycle account", 0, dut.u_counters.cycle_count,
                  issue_cycles + dut.u_counters.stall_count + FLUSH_PENALTY*dut.u_counters.flush_count + PIPE_FILL);

            $display("%-14s %6d %6d %6.2f %6.2f %7d %7d %5d/%-5d %6.1f%%  %0s", name,
                     dut.u_counters.cycle_count, dut.u_counters.retired_count, dut.u_counters.CPI, dut.u_counters.IPC,
                     dut.u_counters.stall_count, dut.u_counters.split_count, dut.u_counters.flush_count, dut.u_counters.branch_count,
                     100.0*FLUSH_PENALTY*dut.u_counters.flush_count/dut.u_counters.cycle_count,
                     errors == errors_in ? "ok" : "WRONG");

            tot_cyc = tot_cyc + dut.u_counters.cycle_count;  tot_ins = tot_ins + dut.u_counters.retired_count;
            tot_st  = tot_st  + dut.u_counters.stall_count;  tot_sp  = tot_sp  + dut.u_counters.split_count;
            tot_br  = tot_br  + dut.u_counters.branch_count; tot_tk  = tot_tk  + dut.u_counters.flush_count;
            log_ipc = log_ipc + $ln((dut.u_counters.retired_count * 1.0) / dut.u_counters.cycle_count);
        end
    endtask

    // ---------------- 1. ALU peak ----------------
    task bench_alu;
        begin
            clear;
            for (i = 0; i < N_ALU/2; i = i + 1) begin
                pkt(I(ADDI,1,1,1),  I(ADDI,2,2,2));
                pkt(I(ADDI,3,3,-1), I(ADDI,4,4,3));
            end
            pkt(HLT, NOP);
            run("ALU peak");
            check("r", 1, dut.u_regfile.regs[1], N_ALU/2);
            check("r", 2, dut.u_regfile.regs[2], N_ALU/2*2);
            check("r", 3, dut.u_regfile.regs[3], 65536 - N_ALU/2);
            check("r", 4, dut.u_regfile.regs[4], N_ALU/2*3);
        end
    endtask

    // ---------------- 2. Fibonacci: mem[i] = F(i) ----------------
    task bench_fib;
        begin
            clear;
            pkt(I(ADDI,1,0,0), I(ADDI,2,0,1));      // 0: r1 = F(0) ; r2 = F(1)
            pkt(I(ADDI,3,0,0), I(ADDI,4,0,N_FIB));  // 1: r3 = i ; r4 = n
            pkt(I(ST,1,3,0),   R(ADD,5,1,2));       // 2: mem[i] = r1 ; r5 = r1 + r2
            pkt(R(ADD,1,2,0),  I(ADDI,3,3,1));      // 3: r1 = r2 ; i++
            pkt(R(ADD,2,5,0),  I(BNE,3,4,-2));      // 4: r2 = r5 ; loop to 2
            pkt(HLT, NOP);
            want[0] = 0; want[1] = 1;
            for (i = 2; i < N_FIB; i = i + 1) want[i] = want[i-1] + want[i-2];
            run("Fibonacci");
        end
    endtask

    // ---------------- 3. Vector add: a at 0, b at 32, c at 64 ----------------
    task bench_vec;
        begin
            clear;
            for (i = 0; i < N_VEC; i = i + 1) begin
                data(i, rnd(65536)); data(32+i, rnd(65536));
                want[64+i] = want[i] + want[32+i];
            end
            pkt(I(ADDI,1,0,0), I(ADDI,2,0,31));     // 0
            pkt(I(ADDI,2,2,1), I(ADDI,6,0,N_VEC-1));// 1: r2 = &b
            pkt(R(ADD,3,2,2),  I(ADDI,6,6,1));      // 2: r3 = &c ; r6 = n
            pkt(I(LD,4,1,0),   I(LD,5,2,0));        // 3: r4 = a[i] ; r5 = b[i]
            pkt(I(ADDI,1,1,1), I(ADDI,2,2,1));      // 4: fills the load delay
            pkt(R(ADD,4,4,5),  I(ADDI,3,3,1));      // 5
            pkt(I(ST,4,3,-1),  I(BNE,1,6,-3));      // 6: c[i] = r4 ; loop to 3
            pkt(HLT, NOP);
            run("Vector add");
        end
    endtask

    // ---------------- 4. Prefix sum in place: x[i] = x[0] + ... + x[i] --------
    // Written without reordering, so lane 1 often depends on lane 0.
    task bench_prefix;
        begin
            clear;
            t = 0;
            for (i = 0; i < N_PRE; i = i + 1) begin
                data(i, rnd(65536)); t = t + want[i]; want[i] = t[15:0];
            end
            pkt(I(ADDI,1,0,0), I(ADDI,4,0,N_PRE));  // 0: r3 (sum) is 0 after reset
            pkt(I(LD,2,1,0),   R(ADD,3,3,2));       // 1: split + stall
            pkt(I(ST,3,1,0),   I(ADDI,1,1,1));      // 2
            pkt(I(BNE,1,4,-2), NOP);                // 3: loop to 1
            pkt(HLT, NOP);
            run("Prefix sum");
        end
    endtask

    // ---------------- 5. Linked list: node = {value, next}, next = 0 ends -----
    function integer node(input integer k);         // scattered node addresses
        node = 2 + 2*((k*7) % N_LIST);
    endfunction
    task bench_list;
        begin
            clear;
            t = 0;
            for (i = 0; i < N_LIST; i = i + 1) begin
                data(node(i), rnd(65536)); t = t + want[node(i)];
                data(node(i)+1, (i == N_LIST-1) ? 0 : node(i+1));
            end
            want[0] = t[15:0];
            pkt(I(ADDI,1,0,node(0)), NOP);          // 0: r1 = head, r2 = sum = 0
            pkt(I(LD,3,1,0),   I(LD,1,1,1));        // 1: r3 = value ; r1 = next
            pkt(R(ADD,2,2,3),  I(BNE,1,0,-1));      // 2: stall ; loop to 1
            pkt(I(ST,2,0,0),   NOP);                // 3
            pkt(HLT, NOP);
            run("Linked list");
        end
    endtask

    // ---------------- 6. Bubble sort, signed, ascending ----------------
    task bench_sort;
        begin
            clear;
            for (i = 0; i < N_SORT; i = i + 1) data(i, rnd(65536));
            for (i = 1; i < N_SORT; i = i + 1)      // expected: insertion sort
                for (j = i; j > 0; j = j - 1)
                    if ($signed(want[j]) < $signed(want[j-1])) begin
                        t = want[j]; want[j] = want[j-1]; want[j-1] = t[15:0];
                    end
            pkt(I(ADDI,2,0,N_SORT-1), I(ADDI,1,0,0));   // 0: r2 = last ; r1 = j
            pkt(I(LD,3,1,0),   I(LD,4,1,1));        // 1: r3 = x[j] ; r4 = x[j+1]
            pkt(I(ADDI,1,1,1), NOP);                // 2: j++ (fills the load delay)
            pkt(I(BLT,4,3,3),  I(BNE,1,2,-2));      // 3: swap at 6, else loop to 1
            pkt(I(ADDI,2,2,-1),I(ADDI,1,0,0));      // 4: end of pass
            pkt(I(BNE,2,0,-4), J(8));               // 5: next pass at 1, or finish
            pkt(I(ST,4,1,-1),  I(ST,3,1,0));        // 6: swap
            pkt(I(BNE,1,2,-6), J(4));               // 7: loop to 1, or end of pass
            pkt(HLT, NOP);                          // 8
            run("Bubble sort");
        end
    endtask

    // ---------------- 7. GCD of N_GCD pairs, results at 32 ----------------
    function integer gcd(input integer x, input integer y);
        integer a, b, r;
        begin
            a = x; b = y;
            while (b != 0) begin r = a % b; a = b; b = r; end
            gcd = a;
        end
    endfunction
    task bench_gcd;
        begin
            clear;
            for (i = 0; i < N_GCD; i = i + 1) begin
                t = 1 + rnd(12);                    // common factor
                data(2*i, t*(1+rnd(40))); data(2*i+1, t*(1+rnd(40)));
                want[32+i] = gcd(want[2*i], want[2*i+1]);
            end
            pkt(I(ADDI,5,0,0), I(ADDI,6,0,2*N_GCD));// 0
            pkt(I(ADDI,7,0,31), NOP);               // 1
            pkt(I(LD,1,5,0),   I(LD,2,5,1));        // 2: a, b
            pkt(I(ADDI,5,5,2), I(ADDI,7,7,1));      // 3
            pkt(I(BEQ,1,2,3),  I(BLT,1,2,2));       // 4: equal -> 7 ; a < b -> 6
            pkt(R(SUB,1,1,2),  J(4));               // 5: a -= b
            pkt(R(SUB,2,2,1),  J(4));               // 6: b -= a
            pkt(I(ST,1,7,0),   I(BNE,5,6,-5));      // 7: store ; next pair at 2
            pkt(HLT, NOP);
            run("GCD");
        end
    endtask

    // ---------------- Main ----------------
    initial begin
        if ($value$plusargs("seed=%d", seed)) $display("seed = %0d", seed);
        if ($test$plusargs("vcd")) begin $dumpfile("bench.vcd"); $dumpvars(0, dut); end

        $display("\n%-14s %6s %6s %6s %6s %7s %7s %11s %7s", "benchmark", "cycles",
                 "instr", "CPI", "IPC", "stalls", "splits", "taken/br   ", "flush");
        bench_alu;  bench_fib;  bench_vec;  bench_prefix;
        bench_list; bench_sort; bench_gcd;
        $display("%-14s %6d %6d %6.2f %6.2f %7d %7d %5d/%-5d %6.1f%%", "TOTAL",
                 tot_cyc, tot_ins, (1.0*tot_cyc)/tot_ins, (1.0*tot_ins)/tot_cyc,
                 tot_st, tot_sp, tot_tk, tot_br, 100.0*FLUSH_PENALTY*tot_tk/tot_cyc);
        $display("Geometric mean IPC: %5.3f", $exp(log_ipc / NUM_BENCH));
        $display("\n%0s (%0d errors)\n", errors ? "FAILED" : "PASSED", errors);
        $finish;
    end
endmodule
