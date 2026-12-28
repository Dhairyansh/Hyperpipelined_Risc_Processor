`timescale 1ns/1ps

// ============================================================================
// split_stage: Stage 4 (ID2). Can the two lanes go together?
//
// If lane 1 needs lane 0's result, or a store is followed by a load, lane 0
// goes first and lane 1 waits in a buffer for one cycle.
// ============================================================================
module split_stage
    import cpu_pkg::*;
(
    input  logic       clk,
    input  logic       reset,
    input  logic       stall,           // load-use stall from ISS
    input  logic       flush,

    input  packet_t    id1,
    input  logic [7:0] id1_pc,

    output packet_t    id2,
    output logic [7:0] id2_pc,
    output logic       id2_second_half, // this is the held half of a split
    output logic       split_stall      // hold Stages 1-3 for one cycle
);
    instr_t     held;                   // lane 1, waiting its turn
    logic [7:0] held_pc;
    logic       held_valid;
    logic       needs_split;

    assign needs_split = depends_on(id1[1], id1[0]) ||
                         (id1[0].valid && id1[0].is_store &&
                          id1[1].valid && id1[1].is_load);

    assign split_stall = needs_split && !held_valid;

    always @(posedge clk) begin
        if (reset) begin
            id2             <= {EMPTY, EMPTY};
            id2_pc          <= 8'd0;
            id2_second_half <= 1'b0;
            held            <= EMPTY;
            held_pc         <= 8'd0;
            held_valid      <= 1'b0;
        end
        else begin
            if (!stall) begin
                if (held_valid) begin               // second half of a split
                    id2             <= {EMPTY, held};
                    id2_pc          <= held_pc;
                    id2_second_half <= 1'b1;
                    held_valid      <= 1'b0;
                end
                else if (needs_split) begin         // first half of a split
                    id2             <= {EMPTY, id1[0]};
                    id2_pc          <= id1_pc;
                    id2_second_half <= 1'b0;
                    held            <= id1[1];
                    held_pc         <= id1_pc;
                    held_valid      <= 1'b1;
                end
                else begin                          // both lanes together
                    id2             <= id1;
                    id2_pc          <= id1_pc;
                    id2_second_half <= 1'b0;
                end
            end
            if (flush) begin
                id2[0].valid <= 1'b0;
                id2[1].valid <= 1'b0;
                held_valid   <= 1'b0;
            end
        end
    end
endmodule
