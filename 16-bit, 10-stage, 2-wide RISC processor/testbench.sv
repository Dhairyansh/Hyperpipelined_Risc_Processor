`timescale 1ns/1ps

module tb_cpu_superscalar_10stage;

    // =====================================================
    // OPCODES
    // =====================================================

    localparam [3:0] ADD  = 4'h0;
    localparam [3:0] SUB  = 4'h1;
    localparam [3:0] AND  = 4'h2;
    localparam [3:0] OR   = 4'h3;
    localparam [3:0] XOR  = 4'h4;
    localparam [3:0] ADDI = 4'h5;
    localparam [3:0] LD   = 4'hD;
    localparam [3:0] ST   = 4'hE;
    localparam [3:0] NOP  = 4'hF;

    // =====================================================
    // DUT SIGNALS & INSTANTIATION
    // =====================================================

    reg clk;
    reg reset;

    integer error_count;
    integer i;

    cpu_superscalar_10stage dut (
        .clk   (clk),
        .reset (reset)
    );

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // =====================================================
    // INSTRUCTION ENCODING HELPERS
    // =====================================================

    function [15:0] enc_r;
        input [3:0] op;
        input [2:0] rd;
        input [2:0] rs1;
        input [2:0] rs2;
        begin
            enc_r = {op, rd, rs1, rs2, 3'b000};
        end
    endfunction

    function [15:0] enc_i;
        input [3:0]        op;
        input [2:0]        rd;
        input [2:0]        rs1;
        input signed [5:0] imm6;
        begin
            enc_i = {op, rd, rs1, imm6[5:0]};
        end
    endfunction

    function [15:0] nop;
        input dummy;
        begin
            nop = {NOP, 12'b0};
        end
    endfunction

    // =====================================================
    // TESTBENCH HELPERS
    // =====================================================

    task reset_and_clear;
        begin
            reset = 1'b1;
            for (i = 0; i < 256; i = i + 1) begin
                dut.imemA[i] = nop(1'b0);
                dut.imemB[i] = nop(1'b0);
                dut.dmem[i]  = 16'h0000;
            end
            @(posedge clk);
            @(posedge clk);
            #1;
            reset = 1'b0;
        end
    endtask

    task step_cycles;
        input integer num_cycles;
        begin
            repeat (num_cycles) @(posedge clk);
            #1;
        end
    endtask

    task check_eq16;
        input [255:0] label;
        input [15:0]  actual;
        input [15:0]  expected;
        begin
            if (actual !== expected) begin
                $display("[FAIL] %0s | expected = 0x%04h (%0d), got = 0x%04h (%0d)",
                         label, expected, expected, actual, actual);
                error_count = error_count + 1;
            end
            else begin
                $display("[PASS] %0s = 0x%04h (%0d)", label, actual, actual);
            end
        end
    endtask

    task check_eq_int;
        input [255:0] label;
        input integer actual;
        input integer expected;
        begin
            if (actual !== expected) begin
                $display("[FAIL] %0s | expected = %0d, got = %0d",
                         label, expected, actual);
                error_count = error_count + 1;
            end
            else begin
                $display("[PASS] %0s = %0d", label, actual);
            end
        end
    endtask

    task check_real_close;
        input [255:0] label;
        input real    actual;
        input real    expected;
        real diff;
        begin
            diff = actual - expected;
            if (diff > 1e-6 || diff < -1e-6) begin
                $display("[FAIL] %0s | expected = %0.6f, got = %0.6f",
                         label, expected, actual);
                error_count = error_count + 1;
            end
            else begin
                $display("[PASS] %0s = %0.6f", label, actual);
            end
        end
    endtask

    // =====================================================
    // MAIN VERIFICATION SUITE
    // =====================================================

    real expected_cpi;
    real expected_ipc;

    initial begin
        error_count = 0;

        // -------------------------------------------------
        // TEST 1: Intra-Packet Split & Back-to-Back EX/MEM Forwarding
        // -------------------------------------------------
        $display("\n=== TEST 1: Intra-Packet Split & EX/MEM Forwarding ===");
        reset_and_clear();

        // PC=0: Lane 1 depends on Lane 0 -> triggers 1 split in ID2,
        // then forwards r1 from EX (Stage 8) into both rs1 and rs2 of ADD.
        dut.imemA[0] = enc_i(ADDI, 3'd1, 3'd0, 6'd10); // r1 = 10
        dut.imemB[0] = enc_r(ADD,  3'd2, 3'd1, 3'd1);  // r2 = r1 + r1 = 20

        // PC=1: Lane 0 reads r2 from EX (Stage 8) and r1 from MEM (Stage 9);
        //       Lane 1 reads r1 from MEM (Stage 9).
        dut.imemA[1] = enc_r(SUB,  3'd3, 3'd2, 3'd1);  // r3 = r2 - r1 = 10
        dut.imemB[1] = enc_i(ADDI, 3'd4, 3'd1, 6'd5);  // r4 = r1 + 5  = 15

        step_cycles(20);

        check_eq16  ("T1: r1",               dut.registers[1],     16'd10);
        check_eq16  ("T1: r2",               dut.registers[2],     16'd20);
        check_eq16  ("T1: r3",               dut.registers[3],     16'd10);
        check_eq16  ("T1: r4",               dut.registers[4],     16'd15);
        check_eq_int("T1: split_count",      dut.split_count,      1);
        check_eq_int("T1: stall_count",      dut.stall_count,      0);
        check_eq_int("T1: forwarding_count", dut.forwarding_count, 5);
        check_eq_int("T1: retired_count",    dut.retired_count,    4);

        // -------------------------------------------------
        // TEST 2: Load-Use Hazard Stall (1-Cycle Stall, No Post-EX Buffer)
        // -------------------------------------------------
        $display("\n=== TEST 2: Load-Use Hazard Stall & MEM Forwarding ===");
        reset_and_clear();

        dut.dmem[16] = 16'h1234;

        dut.imemA[0] = enc_i(ADDI, 3'd1, 3'd0, 6'd12); // r1 = 12
        dut.imemA[1] = enc_i(LD,   3'd2, 3'd1, 6'd4);  // r2 = dmem[12 + 4] = 0x1234
        dut.imemA[2] = enc_i(ADDI, 3'd3, 3'd2, 6'd1);  // r3 = r2 + 1 = 0x1235 (1-cycle stall)
        dut.imemA[3] = enc_i(ST,   3'd3, 3'd1, 6'd8);  // dmem[12 + 8] = r3 = 0x1235

        step_cycles(22);

        check_eq16  ("T2: r1",            dut.registers[1],  16'd12);
        check_eq16  ("T2: r2 (loaded)",   dut.registers[2],  16'h1234);
        check_eq16  ("T2: r3 (post-LD)",  dut.registers[3],  16'h1235);
        check_eq16  ("T2: dmem[20]",      dut.dmem[20],      16'h1235);
        check_eq_int("T2: stall_count",   dut.stall_count,   1);
        check_eq_int("T2: split_count",   dut.split_count,   0);
        check_eq_int("T2: retired_count", dut.retired_count, 4);

        // -------------------------------------------------
        // TEST 3: Store-to-Load Memory Hazard (Intra-Packet Split, 0-Cycle Stall)
        // -------------------------------------------------
        $display("\n=== TEST 3: Store-to-Load Memory Hazard Handling ===");
        reset_and_clear();

        dut.dmem[4] = 16'h00AA;

        // PC=0: Prepare address base (r1 = 4) and store data (r2 = 25)
        dut.imemA[0] = enc_i(ADDI, 3'd1, 3'd0, 6'd4);    // r1 = 4
        dut.imemB[0] = enc_i(ADDI, 3'd2, 3'd0, 6'd25);   // r2 = 25

        // PC=1: Same-packet ST in Lane 0 followed by LD in Lane 1 to same address.
        // ID2 splits ST and LD so ST commits to dmem one cycle before LD reads it.
        dut.imemA[1] = enc_i(ST,   3'd2, 3'd1, 6'd0);    // dmem[4] = 25
        dut.imemB[1] = enc_i(LD,   3'd3, 3'd1, 6'd0);    // r3 = dmem[4] -> must read 25, not 0x00AA

        step_cycles(22);

        check_eq16  ("T3: dmem[4]",       dut.dmem[4],       16'd25);
        check_eq16  ("T3: r3 (post-ST)",  dut.registers[3],  16'd25);
        check_eq_int("T3: split_count",   dut.split_count,   1);
        check_eq_int("T3: stall_count",   dut.stall_count,   0);
        check_eq_int("T3: retired_count", dut.retired_count, 4);

        // -------------------------------------------------
        // TEST 4: Cross-Stage WB Bypass & Intra-Packet WAW Priority
        // -------------------------------------------------
        $display("\n=== TEST 4: WB Bypass & Intra-Packet WAW Priority ===");
        reset_and_clear();

        // PC=0: Intra-packet WAW on r5 (Lane 1 is younger and must win)
        dut.imemA[0] = enc_i(ADDI, 3'd5, 3'd0, 6'd11);   // r5 = 11 (older)
        dut.imemB[0] = enc_i(ADDI, 3'd5, 3'd0, 6'd22);   // r5 = 22 (younger)

        // PC=5: Separated by 4 NOP packets so PC=0 is in WB when PC=5 is in RR1
        dut.imemA[5] = enc_i(ADDI, 3'd6, 3'd5, 6'd8);    // r6 = 22 + 8 = 30

        step_cycles(22);

        check_eq16  ("T4: r5 (WAW winner)", dut.registers[5],  16'd22);
        check_eq16  ("T4: r6 (WB bypass)",  dut.registers[6],  16'd30);
        check_eq_int("T4: split_count",     dut.split_count,   0);
        check_eq_int("T4: stall_count",     dut.stall_count,   0);
        check_eq_int("T4: retired_count",   dut.retired_count, 3);

        // -------------------------------------------------
        // TEST 5: r0 Hardwiring Guard (WB & Forwarding)
        // -------------------------------------------------
        $display("\n=== TEST 5: r0 Hardwiring Protection ===");
        reset_and_clear();

        dut.imemA[0] = enc_i(ADDI, 3'd1, 3'd0, 6'd7);    // r1 = 7
        dut.imemB[0] = enc_i(ADDI, 3'd0, 3'd0, 6'd31);   // r0 <- 31 (ignored)
        dut.imemA[1] = enc_r(ADD,  3'd2, 3'd0, 3'd1);    // r2 = 0 + 7 = 7
        dut.imemB[1] = enc_r(SUB,  3'd3, 3'd1, 3'd0);    // r3 = 7 - 0 = 7

        step_cycles(20);

        check_eq16  ("T5: r0 remains 0",  dut.registers[0],  16'd0);
        check_eq16  ("T5: r1",            dut.registers[1],  16'd7);
        check_eq16  ("T5: r2",            dut.registers[2],  16'd7);
        check_eq16  ("T5: r3",            dut.registers[3],  16'd7);
        check_eq_int("T5: split_count",   dut.split_count,   0);
        check_eq_int("T5: retired_count", dut.retired_count, 4);

        // -------------------------------------------------
        // TEST 6: Dual-Issue Superscalar Throughput & CPI / IPC
        // -------------------------------------------------
        $display("\n=== TEST 6: Dual-Issue Throughput & CPI / IPC ===");
        reset_and_clear();

        dut.imemA[0] = enc_i(ADDI, 3'd1, 3'd0, 6'd1);
        dut.imemB[0] = enc_i(ADDI, 3'd2, 3'd0, 6'd2);
        dut.imemA[1] = enc_i(ADDI, 3'd3, 3'd0, 6'd3);
        dut.imemB[1] = enc_i(ADDI, 3'd4, 3'd0, 6'd4);
        dut.imemA[2] = enc_i(ADDI, 3'd5, 3'd0, 6'd5);
        dut.imemB[2] = enc_i(ADDI, 3'd6, 3'd0, 6'd6);

        step_cycles(20);

        check_eq16  ("T6: r1",               dut.registers[1],     16'd1);
        check_eq16  ("T6: r2",               dut.registers[2],     16'd2);
        check_eq16  ("T6: r3",               dut.registers[3],     16'd3);
        check_eq16  ("T6: r4",               dut.registers[4],     16'd4);
        check_eq16  ("T6: r5",               dut.registers[5],     16'd5);
        check_eq16  ("T6: r6",               dut.registers[6],     16'd6);
        check_eq_int("T6: retired_count",    dut.retired_count,    6);
        check_eq_int("T6: cycle_count",      dut.cycle_count,      20);
        check_eq_int("T6: split_count",      dut.split_count,      0);
        check_eq_int("T6: stall_count",      dut.stall_count,      0);
        check_eq_int("T6: forwarding_count", dut.forwarding_count, 0);

        expected_cpi = 20.0 / 6.0;
        expected_ipc = 6.0 / 20.0;
        check_real_close("T6: CPI", dut.CPI, expected_cpi);
        check_real_close("T6: IPC", dut.IPC, expected_ipc);

        // -------------------------------------------------
        // TEST 7: Practical Workload IPC (100 Insts: Split + Stall + Forwarding)
        // -------------------------------------------------
        $display("\n=== TEST 7: Practical Workload IPC (Split + Stall + Forwarding) ===");
        reset_and_clear();

        // Initialize 10 input elements in dmem[0..9]
        for (i = 0; i < 10; i = i + 1) begin
            dut.dmem[i] = 16'd100 + i;
        end

        // 10 iterations x 5 packets (100 instructions total)
        // Per iteration: 1 stall (Load-Use), 1 split (intra-packet RAW), 8 forwards
        for (i = 0; i < 10; i = i + 1) begin
            // Packet 0: Setup index r1 = i, constant r2 = 5 (dual-issue, independent)
            dut.imemA[5*i + 0] = enc_i(ADDI, 3'd1, 3'd0, i[5:0]); // r1 = i
            dut.imemB[5*i + 0] = enc_i(ADDI, 3'd2, 3'd0, 6'd5);   // r2 = 5

            // Packet 1: Load dmem[i] + ALU (EX forwards: r1, r2 -> 2 forwards)
            dut.imemA[5*i + 1] = enc_i(LD,   3'd3, 3'd1, 6'd0);   // r3 = dmem[i]
            dut.imemB[5*i + 1] = enc_i(ADDI, 3'd4, 3'd2, 6'd3);   // r4 = 8

            // Packet 2: Load-Use hazard on r3 -> 1 STALL, then MEM forwards r3, r4 (2 forwards)
            dut.imemA[5*i + 2] = enc_r(ADD,  3'd5, 3'd3, 3'd4);   // r5 = dmem[i] + 8
            dut.imemB[5*i + 2] = enc_i(ADDI, 3'd6, 3'd0, 6'd20);  // r6 = 20

            // Packet 3: Intra-packet RAW on r7 -> 1 SPLIT; EX forwards r5, r6, r7 (3 forwards)
            dut.imemA[5*i + 3] = enc_r(ADD,  3'd7, 3'd5, 3'd6);   // r7 = dmem[i] + 28
            dut.imemB[5*i + 3] = enc_r(SUB,  3'd5, 3'd7, 3'd2);   // r5 = dmem[i] + 23

            // Packet 4: Store result to dmem[20 + i] (EX forwards store data r5 -> 1 forward)
            dut.imemA[5*i + 4] = enc_i(ST,   3'd5, 3'd1, 6'd20);  // dmem[20 + i] = dmem[i] + 23
            dut.imemB[5*i + 4] = enc_i(ADDI, 3'd2, 3'd0, 6'd1);   // independent dual-issue ALU
        end

        // 50 packets + 10 splits + 10 stalls = 70 issue cycles; +10 pipeline fill = 80 cycles
        step_cycles(80);

        for (i = 0; i < 10; i = i + 1) begin
            check_eq16("T7: dmem[20+i]", dut.dmem[20 + i], 16'd123 + i);
        end

        check_eq_int("T7: retired_count",    dut.retired_count,    100);
        check_eq_int("T7: cycle_count",      dut.cycle_count,      80);
        check_eq_int("T7: split_count",      dut.split_count,      10);
        check_eq_int("T7: stall_count",      dut.stall_count,      10);
        check_eq_int("T7: forwarding_count", dut.forwarding_count, 80);

        expected_cpi = 80.0 / 100.0;
        expected_ipc = 100.0 / 80.0;
        check_real_close("T7: CPI", dut.CPI, expected_cpi);
        check_real_close("T7: IPC", dut.IPC, expected_ipc);
      
      
      
      
        // -------------------------------------------------
        // FINAL SUMMARY
        // -------------------------------------------------
        $display("\n====================================================");
        if (error_count == 0)
            $display("ALL TESTS PASSED (0 errors)");
        else
            $display("TESTS FAILED (%0d error(s))", error_count);
        $display("====================================================\n");

        $finish;
    end

endmodule
