`timescale 1ns/1ps

// ============================================================================
// fetch_stage: Stage 1 (IF1) and Stage 2 (IF2)
//   IF1: program counter; the instruction memory reads at the same time
//   IF2: turns NOPs and unused opcodes into empty slots
// ============================================================================
module fetch_stage
    import cpu_pkg::*;
(
    input  logic        clk,
    input  logic        reset,
    input  logic        hold,           // stall or split: keep everything
    input  logic        flush,          // taken branch or HALT
    input  logic        flush_is_halt,
    input  logic [7:0]  flush_pc,

    output logic [7:0]  pc,             // address sent to instruction memory
    input  logic [15:0] mem_inst0,      // packet read from instruction memory
    input  logic [15:0] mem_inst1,

    output logic        if1_valid,
    output logic [1:0]  if2_valid,
    output data_t       if2_inst,
    output logic [7:0]  if2_pc
);
    logic       fetch_stop;             // HALT seen: fetch nothing more
    logic [7:0] if1_pc;

    always @(posedge clk) begin
        if (reset) begin
            pc         <= 8'd0;
            fetch_stop <= 1'b0;
            if1_valid  <= 1'b0;
            if1_pc     <= 8'd0;
            if2_valid  <= 2'b00;
            if2_inst   <= {NOP_INST, NOP_INST};
            if2_pc     <= 8'd0;
        end
        else begin
            if (!hold) begin
                // Stage 1: IF1
                if1_valid <= !fetch_stop;
                if1_pc    <= pc;
                if (!fetch_stop)
                    pc <= pc + 8'd1;

                // Stage 2: IF2
                if2_valid[0] <= if1_valid && is_real_inst(mem_inst0);
                if2_valid[1] <= if1_valid && is_real_inst(mem_inst1);
                if2_inst[0]  <= is_real_inst(mem_inst0) ? mem_inst0 : NOP_INST;
                if2_inst[1]  <= is_real_inst(mem_inst1) ? mem_inst1 : NOP_INST;
                if2_pc       <= if1_pc;
            end

            // Placed last, so a flush overrides the lines above
            if (flush) begin
                if1_valid <= 1'b0;
                if2_valid <= 2'b00;
                if (flush_is_halt)
                    fetch_stop <= 1'b1;
                else
                    pc <= flush_pc;
            end
        end
    end
endmodule
