`timescale 1ns/1ps

// ============================================================================
// 10-Stage, 2-Wide In-Order Superscalar 16-Bit RISC Processor
//
// Pipeline Stages (No buffer stages after Execution):
//   Stage 1 (IF1) : Program Counter & Dual Instruction Fetch
//   Stage 2 (IF2) : Fetch Alignment Buffer (strictly necessary decoupling buffer)
//   Stage 3 (ID1) : Instruction Decode & Control Signal Generation
//   Stage 4 (ID2) : Intra-Packet Dependency Check & Packet Split Buffer
//   Stage 5 (RR1) : Register File Read (with WB bypass)
//   Stage 6 (RR2) : Operand Bypass & Immediate Selection
//   Stage 7 (ISS) : Pre-Execution Issue Buffer (strictly necessary hazard gate)
//   Stage 8 (EX)  : Forwarding Network, ALU Execution & Address Calculation
//   Stage 9 (MEM) : Data Memory Read/Write (directly after EX, no buffer)
//   Stage 10 (WB) : Architectural Register Write-Back & CPI/IPC Accounting
// ============================================================================

module cpu_superscalar_10stage (
    input wire clk,
    input wire reset
);

    // =====================================================
    // OPCODES (16-Bit RISC ISA)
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
    // ARCHITECTURAL STATE
    // =====================================================

    reg [15:0] registers [0:7];
    reg [15:0] dmem      [0:255];

    reg [15:0] imemA     [0:255];
    reg [15:0] imemB     [0:255];

    reg [7:0]  pc;

    // =====================================================
    // PERFORMANCE COUNTERS
    // =====================================================

    integer cycle_count;
    integer retired_count;
    integer stall_count;
    integer split_count;
    integer forwarding_count;

    real CPI;
    real IPC;

    // =====================================================
    // PIPELINE REGISTERS (Stages 1 to 10, 2 Lanes Wide)
    // =====================================================

    reg [1:0]  valid [1:10];
    reg [15:0] inst  [1:10][0:1];

    // Decoded Control & Fields (Generated in Stage 3 ID1, carried to WB)
    reg [3:0]  dec_op        [3:10][0:1];
    reg [2:0]  dec_rd        [3:10][0:1];
    reg [2:0]  dec_rs1       [3:10][0:1];
    reg [2:0]  dec_rs2       [3:10][0:1];
    reg [15:0] dec_imm       [3:10][0:1];
    reg        dec_uses_a    [3:10][0:1];
    reg        dec_uses_b    [3:10][0:1];
    reg        dec_writes_rd [3:10][0:1];
    reg        dec_is_load   [3:10][0:1];
    reg        dec_is_store  [3:10][0:1];

    // Operand & Store-Data Pipeline Registers (Stages 5 RR1 to 7 ISS)
    reg [15:0] operand_a [5:7][0:1];
    reg [15:0] operand_b [5:7][0:1];
    reg [15:0] store_op  [5:7][0:1];

    // Execution & Memory Results (Stages 8 EX to 10 WB — NO buffer after EX)
    reg [15:0] result     [8:10][0:1];
    reg [15:0] store_data [8:8][0:1];

    // =====================================================
    // SPLIT BUFFER (Strictly necessary for intra-packet split)
    // =====================================================

    reg        split_pending;
    reg [15:0] split_instruction;
    reg [3:0]  split_op;
    reg [2:0]  split_rd;
    reg [2:0]  split_rs1;
    reg [2:0]  split_rs2;
    reg [15:0] split_imm;
    reg        split_uses_a;
    reg        split_uses_b;
    reg        split_writes_rd;
    reg        split_is_load;
    reg        split_is_store;

    // =====================================================
    // INSTRUCTION DECODING FUNCTIONS
    // =====================================================

    function [3:0] fn_opcode;
        input [15:0] x;
        begin
            fn_opcode = x[15:12];
        end
    endfunction

    function [2:0] fn_rd;
        input [15:0] x;
        begin
            fn_rd = x[11:9];
        end
    endfunction

    function [2:0] fn_rs1;
        input [15:0] x;
        begin
            fn_rs1 = x[8:6];
        end
    endfunction

    function [2:0] fn_rs2;
        input [15:0] x;
        begin
            fn_rs2 = x[5:3];
        end
    endfunction

    function [15:0] fn_imm;
        input [15:0] x;
        begin
            fn_imm = {{10{x[5]}}, x[5:0]};
        end
    endfunction

    function fn_is_valid;
        input [15:0] x;
        begin
            fn_is_valid = (fn_opcode(x) != NOP);
        end
    endfunction

    function fn_uses_a;
        input [3:0] op;
        begin
            case (op)
                ADD, SUB, AND, OR, XOR, ADDI, LD, ST: fn_uses_a = 1'b1;
                default:                              fn_uses_a = 1'b0;
            endcase
        end
    endfunction

    function fn_uses_b;
        input [3:0] op;
        begin
            case (op)
                ADD, SUB, AND, OR, XOR: fn_uses_b = 1'b1;
                default:                fn_uses_b = 1'b0;
            endcase
        end
    endfunction

    function fn_writes_rd;
        input [3:0] op;
        begin
            case (op)
                ADD, SUB, AND, OR, XOR, ADDI, LD: fn_writes_rd = 1'b1;
                default:                          fn_writes_rd = 1'b0;
            endcase
        end
    endfunction

    // =====================================================
    // ALU
    // =====================================================

    function [15:0] alu;
        input [3:0]  op;
        input [15:0] a;
        input [15:0] b;
        begin
            case (op)
                ADD, ADDI, LD, ST: alu = a + b;
                SUB:               alu = a - b;
                AND:               alu = a & b;
                OR:                alu = a | b;
                XOR:               alu = a ^ b;
                default:           alu = 16'b0;
            endcase
        end
    endfunction

    // =====================================================
    // DEPENDENCY & HAZARD DETECTION
    // =====================================================

    function raw_dependency;
        input        older_valid;
        input        older_writes_rd;
        input [2:0]  older_rd;
        input        younger_valid;
        input        younger_uses_a;
        input [2:0]  younger_rs1;
        input        younger_uses_b;
        input [2:0]  younger_rs2;
        input        younger_is_store;
        input [2:0]  younger_rd;
        begin
            raw_dependency = 1'b0;

            if (older_valid && younger_valid && older_writes_rd && (older_rd != 3'd0)) begin
                if (younger_uses_a && (older_rd == younger_rs1))
                    raw_dependency = 1'b1;
                if (younger_uses_b && (older_rd == younger_rs2))
                    raw_dependency = 1'b1;
                if (younger_is_store && (older_rd == younger_rd))
                    raw_dependency = 1'b1;
            end
        end
    endfunction

    // Intra-packet dependency in Stage 4 (ID2):
    // Splits Lane 0 and Lane 1 on RAW dependency or Store-to-Load ordering.
    wire id2_needs_split;
    wire split_stall;

    assign id2_needs_split =
        valid[3][0] && valid[3][1] && (
            raw_dependency(
                valid[3][0], dec_writes_rd[3][0], dec_rd[3][0],
                valid[3][1], dec_uses_a[3][1],    dec_rs1[3][1],
                dec_uses_b[3][1], dec_rs2[3][1],
                dec_is_store[3][1], dec_rd[3][1]
            ) ||
            (dec_is_store[3][0] && dec_is_load[3][1])
        );

    assign split_stall = (!split_pending) && id2_needs_split;

    // Inter-instruction Load-Use RAW hazard gate at Stage 7 (ISS) against Stage 8 (EX).
    // (Inter-packet ST->LD does not need a stall because ST in Stage 8 writes dmem
    //  on the clock edge before LD in Stage 7 reaches Stage 9.)
    wire hazard_stall;

    assign hazard_stall =
        (valid[7][0] && (
            (valid[8][0] && dec_is_load[8][0] && raw_dependency(
                valid[8][0], dec_writes_rd[8][0], dec_rd[8][0],
                valid[7][0], dec_uses_a[7][0],    dec_rs1[7][0],
                dec_uses_b[7][0], dec_rs2[7][0],
                dec_is_store[7][0], dec_rd[7][0]
            )) ||
            (valid[8][1] && dec_is_load[8][1] && raw_dependency(
                valid[8][1], dec_writes_rd[8][1], dec_rd[8][1],
                valid[7][0], dec_uses_a[7][0],    dec_rs1[7][0],
                dec_uses_b[7][0], dec_rs2[7][0],
                dec_is_store[7][0], dec_rd[7][0]
            ))
        )) ||
        (valid[7][1] && (
            (valid[8][0] && dec_is_load[8][0] && raw_dependency(
                valid[8][0], dec_writes_rd[8][0], dec_rd[8][0],
                valid[7][1], dec_uses_a[7][1],    dec_rs1[7][1],
                dec_uses_b[7][1], dec_rs2[7][1],
                dec_is_store[7][1], dec_rd[7][1]
            )) ||
            (valid[8][1] && dec_is_load[8][1] && raw_dependency(
                valid[8][1], dec_writes_rd[8][1], dec_rd[8][1],
                valid[7][1], dec_uses_a[7][1],    dec_rs1[7][1],
                dec_uses_b[7][1], dec_rs2[7][1],
                dec_is_store[7][1], dec_rd[7][1]
            ))
        ));

    // =====================================================
    // REGISTER READ WITH WB BYPASS (r0 Hardwired to 0)
    // =====================================================

    function [15:0] read_reg_wb_bypass;
        input [2:0]  reg_addr;
        input [15:0] fallback_val;
        begin
            if (reg_addr == 3'd0) begin
                read_reg_wb_bypass = 16'b0;
            end
            else if (valid[10][1] && dec_writes_rd[10][1] && (dec_rd[10][1] == reg_addr)) begin
                read_reg_wb_bypass = result[10][1];
            end
            else if (valid[10][0] && dec_writes_rd[10][0] && (dec_rd[10][0] == reg_addr)) begin
                read_reg_wb_bypass = result[10][0];
            end
            else begin
                read_reg_wb_bypass = fallback_val;
            end
        end
    endfunction

    // =====================================================
    // FORWARDING UNIT: EX (Stage 8) > MEM (Stage 9) > WB (Stage 10)
    // Returns {hit_flag, forwarded_value[15:0]}
    // =====================================================

    function [16:0] forward_lookup;
        input [2:0]  source;
        input [15:0] original;

        reg        found;
        reg [15:0] val;
        begin
            val   = original;
            found = 1'b0;

            if (source != 3'd0) begin

                // Priority 1: EX (Stage 8) - Lane 1 then Lane 0
                if (!found && valid[8][1] && dec_writes_rd[8][1] &&
                    !dec_is_load[8][1] && (dec_rd[8][1] == source)) begin
                    val   = result[8][1];
                    found = 1'b1;
                end

                if (!found && valid[8][0] && dec_writes_rd[8][0] &&
                    !dec_is_load[8][0] && (dec_rd[8][0] == source)) begin
                    val   = result[8][0];
                    found = 1'b1;
                end

                // Priority 2: MEM (Stage 9) - Lane 1 then Lane 0
                if (!found && valid[9][1] && dec_writes_rd[9][1] &&
                    (dec_rd[9][1] == source)) begin
                    val   = result[9][1];
                    found = 1'b1;
                end

                if (!found && valid[9][0] && dec_writes_rd[9][0] &&
                    (dec_rd[9][0] == source)) begin
                    val   = result[9][0];
                    found = 1'b1;
                end

                // Priority 3: WB (Stage 10) - Lane 1 then Lane 0
                if (!found && valid[10][1] && dec_writes_rd[10][1] &&
                    (dec_rd[10][1] == source)) begin
                    val   = result[10][1];
                    found = 1'b1;
                end

                if (!found && valid[10][0] && dec_writes_rd[10][0] &&
                    (dec_rd[10][0] == source)) begin
                    val   = result[10][0];
                    found = 1'b1;
                end
            end

            forward_lookup = {found, val};
        end
    endfunction

    // =====================================================
    // MEMORY READ
    // =====================================================

    function [15:0] memory_read;
        input [15:0] address;
        begin
            memory_read = dmem[address[7:0]];
        end
    endfunction

    // =====================================================
    // PIPELINE SEQUENTIAL LOGIC
    // =====================================================

    integer i;
    integer j;
    integer fwd_inc;
    integer next_cycle_count;
    integer next_retired_count;

    reg [16:0] fwd_res;
    reg [15:0] alu_in_a;
    reg [15:0] alu_in_b;
    reg [3:0]  tmp_op;

    always @(posedge clk) begin

        if (reset) begin

            pc                <= 8'd0;
            split_pending     <= 1'b0;
            split_instruction <= {NOP, 12'b0};
            split_op          <= NOP;
            split_rd          <= 3'd0;
            split_rs1         <= 3'd0;
            split_rs2         <= 3'd0;
            split_imm         <= 16'b0;
            split_uses_a      <= 1'b0;
            split_uses_b      <= 1'b0;
            split_writes_rd   <= 1'b0;
            split_is_load     <= 1'b0;
            split_is_store    <= 1'b0;

            cycle_count       <= 0;
            retired_count     <= 0;
            stall_count       <= 0;
            split_count       <= 0;
            forwarding_count  <= 0;

            CPI               <= 0.0;
            IPC               <= 0.0;

            for (i = 0; i < 8; i = i + 1) begin
                registers[i] <= 16'b0;
            end

            for (i = 1; i <= 10; i = i + 1) begin
                valid[i] <= 2'b00;
                for (j = 0; j < 2; j = j + 1) begin
                    inst[i][j] <= {NOP, 12'b0};
                end
            end

            for (i = 3; i <= 10; i = i + 1) begin
                for (j = 0; j < 2; j = j + 1) begin
                    dec_op[i][j]        <= NOP;
                    dec_rd[i][j]        <= 3'd0;
                    dec_rs1[i][j]       <= 3'd0;
                    dec_rs2[i][j]       <= 3'd0;
                    dec_imm[i][j]       <= 16'b0;
                    dec_uses_a[i][j]    <= 1'b0;
                    dec_uses_b[i][j]    <= 1'b0;
                    dec_writes_rd[i][j] <= 1'b0;
                    dec_is_load[i][j]   <= 1'b0;
                    dec_is_store[i][j]  <= 1'b0;
                end
            end

            for (i = 5; i <= 7; i = i + 1) begin
                for (j = 0; j < 2; j = j + 1) begin
                    operand_a[i][j] <= 16'b0;
                    operand_b[i][j] <= 16'b0;
                    store_op[i][j]  <= 16'b0;
                end
            end

            for (i = 8; i <= 10; i = i + 1) begin
                for (j = 0; j < 2; j = j + 1) begin
                    result[i][j] <= 16'b0;
                end
            end

            for (j = 0; j < 2; j = j + 1) begin
                store_data[8][j] <= 16'b0;
            end

        end
        else begin

            fwd_inc      = 0;
            registers[0] <= 16'b0;

            // =================================================
            // STAGE 10: WB (Write-Back)
            // =================================================

            valid[10] <= valid[9];

            for (j = 0; j < 2; j = j + 1) begin
                inst[10][j]          <= inst[9][j];
                dec_op[10][j]        <= dec_op[9][j];
                dec_rd[10][j]        <= dec_rd[9][j];
                dec_rs1[10][j]       <= dec_rs1[9][j];
                dec_rs2[10][j]       <= dec_rs2[9][j];
                dec_imm[10][j]       <= dec_imm[9][j];
                dec_uses_a[10][j]    <= dec_uses_a[9][j];
                dec_uses_b[10][j]    <= dec_uses_b[9][j];
                dec_writes_rd[10][j] <= dec_writes_rd[9][j];
                dec_is_load[10][j]   <= dec_is_load[9][j];
                dec_is_store[10][j]  <= dec_is_store[9][j];
                result[10][j]        <= result[9][j];

                if (valid[10][j] && dec_writes_rd[10][j] && (dec_rd[10][j] != 3'd0)) begin
                    registers[dec_rd[10][j]] <= result[10][j];
                end
            end

            // =================================================
            // STAGE 9: MEM (Data Memory Access — Directly after EX)
            // =================================================

            valid[9] <= valid[8];

            for (j = 0; j < 2; j = j + 1) begin
                inst[9][j]          <= inst[8][j];
                dec_op[9][j]        <= dec_op[8][j];
                dec_rd[9][j]        <= dec_rd[8][j];
                dec_rs1[9][j]       <= dec_rs1[8][j];
                dec_rs2[9][j]       <= dec_rs2[8][j];
                dec_imm[9][j]       <= dec_imm[8][j];
                dec_uses_a[9][j]    <= dec_uses_a[8][j];
                dec_uses_b[9][j]    <= dec_uses_b[8][j];
                dec_writes_rd[9][j] <= dec_writes_rd[8][j];
                dec_is_load[9][j]   <= dec_is_load[8][j];
                dec_is_store[9][j]  <= dec_is_store[8][j];

                if (valid[8][j]) begin
                    if (dec_is_load[8][j]) begin
                        result[9][j] <= memory_read(result[8][j]);
                    end
                    else begin
                        result[9][j] <= result[8][j];
                    end

                    if (dec_is_store[8][j]) begin
                        dmem[result[8][j][7:0]] <= store_data[8][j];
                    end
                end
                else begin
                    result[9][j] <= 16'b0;
                end
            end

            // =================================================
            // STAGE 8: EX (Execution & Forwarding — No buffer stages follow)
            // =================================================

            if (hazard_stall) begin

                valid[8] <= 2'b00;

                for (j = 0; j < 2; j = j + 1) begin
                    inst[8][j]          <= {NOP, 12'b0};
                    dec_op[8][j]        <= NOP;
                    dec_rd[8][j]        <= 3'd0;
                    dec_rs1[8][j]       <= 3'd0;
                    dec_rs2[8][j]       <= 3'd0;
                    dec_imm[8][j]       <= 16'b0;
                    dec_uses_a[8][j]    <= 1'b0;
                    dec_uses_b[8][j]    <= 1'b0;
                    dec_writes_rd[8][j] <= 1'b0;
                    dec_is_load[8][j]   <= 1'b0;
                    dec_is_store[8][j]  <= 1'b0;
                    result[8][j]        <= 16'b0;
                    store_data[8][j]    <= 16'b0;
                end

            end
            else begin

                valid[8] <= valid[7];

                for (j = 0; j < 2; j = j + 1) begin
                    inst[8][j]          <= inst[7][j];
                    dec_op[8][j]        <= dec_op[7][j];
                    dec_rd[8][j]        <= dec_rd[7][j];
                    dec_rs1[8][j]       <= dec_rs1[7][j];
                    dec_rs2[8][j]       <= dec_rs2[7][j];
                    dec_imm[8][j]       <= dec_imm[7][j];
                    dec_uses_a[8][j]    <= dec_uses_a[7][j];
                    dec_uses_b[8][j]    <= dec_uses_b[7][j];
                    dec_writes_rd[8][j] <= dec_writes_rd[7][j];
                    dec_is_load[8][j]   <= dec_is_load[7][j];
                    dec_is_store[8][j]  <= dec_is_store[7][j];

                    if (valid[7][j]) begin

                        alu_in_a = operand_a[7][j];
                        if (dec_uses_a[7][j]) begin
                            fwd_res  = forward_lookup(dec_rs1[7][j], operand_a[7][j]);
                            alu_in_a = fwd_res[15:0];
                            if (fwd_res[16])
                                fwd_inc = fwd_inc + 1;
                        end

                        if (dec_uses_b[7][j]) begin
                            fwd_res  = forward_lookup(dec_rs2[7][j], operand_b[7][j]);
                            alu_in_b = fwd_res[15:0];
                            if (fwd_res[16])
                                fwd_inc = fwd_inc + 1;
                        end
                        else begin
                            alu_in_b = dec_imm[7][j];
                        end

                        result[8][j] <= alu(dec_op[7][j], alu_in_a, alu_in_b);

                        if (dec_is_store[7][j]) begin
                            fwd_res          = forward_lookup(dec_rd[7][j], store_op[7][j]);
                            store_data[8][j] <= fwd_res[15:0];
                            if (fwd_res[16])
                                fwd_inc = fwd_inc + 1;
                        end
                        else begin
                            store_data[8][j] <= 16'b0;
                        end
                    end
                    else begin
                        result[8][j]     <= 16'b0;
                        store_data[8][j] <= 16'b0;
                    end
                end
            end

            // =================================================
            // STAGES 1-7: FRONT-END & ISSUE (Freeze on hazard_stall)
            // =================================================

            if (hazard_stall) begin

                stall_count <= stall_count + 1;

                // Keep held Stage 5-7 operands coherent with concurrent WB commits
                for (j = 0; j < 2; j = j + 1) begin
                    if (valid[7][j]) begin
                        operand_a[7][j] <= read_reg_wb_bypass(dec_rs1[7][j], operand_a[7][j]);
                        operand_b[7][j] <= read_reg_wb_bypass(dec_rs2[7][j], operand_b[7][j]);
                        store_op[7][j]  <= read_reg_wb_bypass(dec_rd[7][j],  store_op[7][j]);
                    end
                    if (valid[6][j]) begin
                        operand_a[6][j] <= read_reg_wb_bypass(dec_rs1[6][j], operand_a[6][j]);
                        operand_b[6][j] <= read_reg_wb_bypass(dec_rs2[6][j], operand_b[6][j]);
                        store_op[6][j]  <= read_reg_wb_bypass(dec_rd[6][j],  store_op[6][j]);
                    end
                    if (valid[5][j]) begin
                        operand_a[5][j] <= read_reg_wb_bypass(dec_rs1[5][j], operand_a[5][j]);
                        operand_b[5][j] <= read_reg_wb_bypass(dec_rs2[5][j], operand_b[5][j]);
                        store_op[5][j]  <= read_reg_wb_bypass(dec_rd[5][j],  store_op[5][j]);
                    end
                end

            end
            else begin

                // ---------------------------------------------
                // STAGE 7: ISS (Pre-Execution Issue Buffer)
                // ---------------------------------------------

                valid[7] <= valid[6];

                for (j = 0; j < 2; j = j + 1) begin
                    inst[7][j]          <= inst[6][j];
                    dec_op[7][j]        <= dec_op[6][j];
                    dec_rd[7][j]        <= dec_rd[6][j];
                    dec_rs1[7][j]       <= dec_rs1[6][j];
                    dec_rs2[7][j]       <= dec_rs2[6][j];
                    dec_imm[7][j]       <= dec_imm[6][j];
                    dec_uses_a[7][j]    <= dec_uses_a[6][j];
                    dec_uses_b[7][j]    <= dec_uses_b[6][j];
                    dec_writes_rd[7][j] <= dec_writes_rd[6][j];
                    dec_is_load[7][j]   <= dec_is_load[6][j];
                    dec_is_store[7][j]  <= dec_is_store[6][j];

                    if (valid[6][j]) begin
                        operand_a[7][j] <= read_reg_wb_bypass(dec_rs1[6][j], operand_a[6][j]);
                        operand_b[7][j] <= read_reg_wb_bypass(dec_rs2[6][j], operand_b[6][j]);
                        store_op[7][j]  <= read_reg_wb_bypass(dec_rd[6][j],  store_op[6][j]);
                    end
                    else begin
                        operand_a[7][j] <= 16'b0;
                        operand_b[7][j] <= 16'b0;
                        store_op[7][j]  <= 16'b0;
                    end
                end

                // ---------------------------------------------
                // STAGE 6: RR2 (Operand Bypass & Alignment)
                // ---------------------------------------------

                valid[6] <= valid[5];

                for (j = 0; j < 2; j = j + 1) begin
                    inst[6][j]          <= inst[5][j];
                    dec_op[6][j]        <= dec_op[5][j];
                    dec_rd[6][j]        <= dec_rd[5][j];
                    dec_rs1[6][j]       <= dec_rs1[5][j];
                    dec_rs2[6][j]       <= dec_rs2[5][j];
                    dec_imm[6][j]       <= dec_imm[5][j];
                    dec_uses_a[6][j]    <= dec_uses_a[5][j];
                    dec_uses_b[6][j]    <= dec_uses_b[5][j];
                    dec_writes_rd[6][j] <= dec_writes_rd[5][j];
                    dec_is_load[6][j]   <= dec_is_load[5][j];
                    dec_is_store[6][j]  <= dec_is_store[5][j];

                    if (valid[5][j]) begin
                        operand_a[6][j] <= read_reg_wb_bypass(dec_rs1[5][j], operand_a[5][j]);
                        operand_b[6][j] <= read_reg_wb_bypass(dec_rs2[5][j], operand_b[5][j]);
                        store_op[6][j]  <= read_reg_wb_bypass(dec_rd[5][j],  store_op[5][j]);
                    end
                    else begin
                        operand_a[6][j] <= 16'b0;
                        operand_b[6][j] <= 16'b0;
                        store_op[6][j]  <= 16'b0;
                    end
                end

                // ---------------------------------------------
                // STAGE 5: RR1 (Architectural Register File Read)
                // ---------------------------------------------

                valid[5] <= valid[4];

                for (j = 0; j < 2; j = j + 1) begin
                    inst[5][j]          <= inst[4][j];
                    dec_op[5][j]        <= dec_op[4][j];
                    dec_rd[5][j]        <= dec_rd[4][j];
                    dec_rs1[5][j]       <= dec_rs1[4][j];
                    dec_rs2[5][j]       <= dec_rs2[4][j];
                    dec_imm[5][j]       <= dec_imm[4][j];
                    dec_uses_a[5][j]    <= dec_uses_a[4][j];
                    dec_uses_b[5][j]    <= dec_uses_b[4][j];
                    dec_writes_rd[5][j] <= dec_writes_rd[4][j];
                    dec_is_load[5][j]   <= dec_is_load[4][j];
                    dec_is_store[5][j]  <= dec_is_store[4][j];

                    if (valid[4][j]) begin
                        operand_a[5][j] <= read_reg_wb_bypass(dec_rs1[4][j], registers[dec_rs1[4][j]]);
                        operand_b[5][j] <= read_reg_wb_bypass(dec_rs2[4][j], registers[dec_rs2[4][j]]);
                        store_op[5][j]  <= read_reg_wb_bypass(dec_rd[4][j],  registers[dec_rd[4][j]]);
                    end
                    else begin
                        operand_a[5][j] <= 16'b0;
                        operand_b[5][j] <= 16'b0;
                        store_op[5][j]  <= 16'b0;
                    end
                end

                // ---------------------------------------------
                // STAGE 4: ID2 (Intra-Packet Dependency & Split)
                // ---------------------------------------------

                if (split_pending) begin

                    valid[4]            <= 2'b01;

                    inst[4][0]          <= split_instruction;
                    dec_op[4][0]        <= split_op;
                    dec_rd[4][0]        <= split_rd;
                    dec_rs1[4][0]       <= split_rs1;
                    dec_rs2[4][0]       <= split_rs2;
                    dec_imm[4][0]       <= split_imm;
                    dec_uses_a[4][0]    <= split_uses_a;
                    dec_uses_b[4][0]    <= split_uses_b;
                    dec_writes_rd[4][0] <= split_writes_rd;
                    dec_is_load[4][0]   <= split_is_load;
                    dec_is_store[4][0]  <= split_is_store;

                    inst[4][1]          <= {NOP, 12'b0};
                    dec_op[4][1]        <= NOP;
                    dec_rd[4][1]        <= 3'd0;
                    dec_rs1[4][1]       <= 3'd0;
                    dec_rs2[4][1]       <= 3'd0;
                    dec_imm[4][1]       <= 16'b0;
                    dec_uses_a[4][1]    <= 1'b0;
                    dec_uses_b[4][1]    <= 1'b0;
                    dec_writes_rd[4][1] <= 1'b0;
                    dec_is_load[4][1]   <= 1'b0;
                    dec_is_store[4][1]  <= 1'b0;

                    split_pending       <= 1'b0;

                end
                else if (id2_needs_split) begin

                    valid[4]            <= 2'b01;

                    inst[4][0]          <= inst[3][0];
                    dec_op[4][0]        <= dec_op[3][0];
                    dec_rd[4][0]        <= dec_rd[3][0];
                    dec_rs1[4][0]       <= dec_rs1[3][0];
                    dec_rs2[4][0]       <= dec_rs2[3][0];
                    dec_imm[4][0]       <= dec_imm[3][0];
                    dec_uses_a[4][0]    <= dec_uses_a[3][0];
                    dec_uses_b[4][0]    <= dec_uses_b[3][0];
                    dec_writes_rd[4][0] <= dec_writes_rd[3][0];
                    dec_is_load[4][0]   <= dec_is_load[3][0];
                    dec_is_store[4][0]  <= dec_is_store[3][0];

                    inst[4][1]          <= {NOP, 12'b0};
                    dec_op[4][1]        <= NOP;
                    dec_rd[4][1]        <= 3'd0;
                    dec_rs1[4][1]       <= 3'd0;
                    dec_rs2[4][1]       <= 3'd0;
                    dec_imm[4][1]       <= 16'b0;
                    dec_uses_a[4][1]    <= 1'b0;
                    dec_uses_b[4][1]    <= 1'b0;
                    dec_writes_rd[4][1] <= 1'b0;
                    dec_is_load[4][1]   <= 1'b0;
                    dec_is_store[4][1]  <= 1'b0;

                    split_pending       <= 1'b1;
                    split_instruction   <= inst[3][1];
                    split_op            <= dec_op[3][1];
                    split_rd            <= dec_rd[3][1];
                    split_rs1           <= dec_rs1[3][1];
                    split_rs2           <= dec_rs2[3][1];
                    split_imm           <= dec_imm[3][1];
                    split_uses_a        <= dec_uses_a[3][1];
                    split_uses_b        <= dec_uses_b[3][1];
                    split_writes_rd     <= dec_writes_rd[3][1];
                    split_is_load       <= dec_is_load[3][1];
                    split_is_store      <= dec_is_store[3][1];

                    split_count         <= split_count + 1;

                end
                else begin

                    valid[4] <= valid[3];

                    for (j = 0; j < 2; j = j + 1) begin
                        inst[4][j]          <= inst[3][j];
                        dec_op[4][j]        <= dec_op[3][j];
                        dec_rd[4][j]        <= dec_rd[3][j];
                        dec_rs1[4][j]       <= dec_rs1[3][j];
                        dec_rs2[4][j]       <= dec_rs2[3][j];
                        dec_imm[4][j]       <= dec_imm[3][j];
                        dec_uses_a[4][j]    <= dec_uses_a[3][j];
                        dec_uses_b[4][j]    <= dec_uses_b[3][j];
                        dec_writes_rd[4][j] <= dec_writes_rd[3][j];
                        dec_is_load[4][j]   <= dec_is_load[3][j];
                        dec_is_store[4][j]  <= dec_is_store[3][j];
                    end
                end

                // ---------------------------------------------
                // STAGES 1-3: IF1, IF2, ID1 (Hold only on initial split cycle)
                // ---------------------------------------------

                if (!split_stall) begin

                    // STAGE 3: ID1 (Instruction Decode)
                    valid[3] <= valid[2];

                    for (j = 0; j < 2; j = j + 1) begin
                        inst[3][j] <= inst[2][j];
                        if (valid[2][j]) begin
                            tmp_op              = fn_opcode(inst[2][j]);
                            dec_op[3][j]        <= tmp_op;
                            dec_rd[3][j]        <= fn_rd(inst[2][j]);
                            dec_rs1[3][j]       <= fn_rs1(inst[2][j]);
                            dec_rs2[3][j]       <= fn_rs2(inst[2][j]);
                            dec_imm[3][j]       <= fn_imm(inst[2][j]);
                            dec_uses_a[3][j]    <= fn_uses_a(tmp_op);
                            dec_uses_b[3][j]    <= fn_uses_b(tmp_op);
                            dec_writes_rd[3][j] <= fn_writes_rd(tmp_op);
                            dec_is_load[3][j]   <= (tmp_op == LD);
                            dec_is_store[3][j]  <= (tmp_op == ST);
                        end
                        else begin
                            dec_op[3][j]        <= NOP;
                            dec_rd[3][j]        <= 3'd0;
                            dec_rs1[3][j]       <= 3'd0;
                            dec_rs2[3][j]       <= 3'd0;
                            dec_imm[3][j]       <= 16'b0;
                            dec_uses_a[3][j]    <= 1'b0;
                            dec_uses_b[3][j]    <= 1'b0;
                            dec_writes_rd[3][j] <= 1'b0;
                            dec_is_load[3][j]   <= 1'b0;
                            dec_is_store[3][j]  <= 1'b0;
                        end
                    end

                    // STAGE 2: IF2 (Fetch Alignment Buffer)
                    valid[2] <= valid[1];

                    for (j = 0; j < 2; j = j + 1) begin
                        inst[2][j] <= inst[1][j];
                    end

                    // STAGE 1: IF1 (Dual Instruction Fetch)
                    valid[1][0] <= fn_is_valid(imemA[pc]);
                    inst[1][0]  <= fn_is_valid(imemA[pc]) ? imemA[pc] : {NOP, 12'b0};

                    valid[1][1] <= fn_is_valid(imemB[pc]);
                    inst[1][1]  <= fn_is_valid(imemB[pc]) ? imemB[pc] : {NOP, 12'b0};

                    pc <= pc + 8'd1;
                end
            end

            // =================================================
            // PERFORMANCE COUNTERS (CPI & IPC)
            // =================================================

            forwarding_count   <= forwarding_count + fwd_inc;

            next_cycle_count   = cycle_count + 1;
            next_retired_count = retired_count + valid[10][0] + valid[10][1];

            cycle_count        <= next_cycle_count;
            retired_count      <= next_retired_count;

            if (next_retired_count > 0) begin
                CPI <= (next_cycle_count * 1.0) / next_retired_count;
                IPC <= (next_retired_count * 1.0) / next_cycle_count;
            end
            else begin
                CPI <= 0.0;
                IPC <= 0.0;
            end

        end
    end

endmodule
