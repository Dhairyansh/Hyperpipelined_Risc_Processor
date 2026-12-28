`timescale 1ns/1ps

// ============================================================================
// decode_stage: Stage 3 (ID1). Decodes both lanes and registers the result.
// ============================================================================
module decode_stage
    import cpu_pkg::*;
(
    input  logic       clk,
    input  logic       reset,
    input  logic       hold,
    input  logic       flush,

    input  logic [1:0] if2_valid,
    input  data_t      if2_inst,
    input  logic [7:0] if2_pc,

    output packet_t    id1,
    output logic [7:0] id1_pc
);
    instr_t d0, d1;

    decoder u_decoder0 (.valid(if2_valid[0]), .inst(if2_inst[0]), .d(d0));
    decoder u_decoder1 (.valid(if2_valid[1]), .inst(if2_inst[1]), .d(d1));

    always @(posedge clk) begin
        if (reset) begin
            id1    <= {EMPTY, EMPTY};
            id1_pc <= 8'd0;
        end
        else begin
            if (!hold) begin
                id1    <= {d1, d0};
                id1_pc <= if2_pc;
            end
            if (flush) begin
                id1[0].valid <= 1'b0;
                id1[1].valid <= 1'b0;
            end
        end
    end
endmodule
