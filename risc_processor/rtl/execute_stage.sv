`timescale 1ns/1ps

// ============================================================================
// execute_stage: Stage 8 (EX)
//
// Each lane selects its operands, runs its ALU and checks for a branch. A taken
// branch or HALT raises flush, which clears Stages 1-7. If that happens in
// lane 0, lane 1 of the same packet is cancelled too.
// ============================================================================
module execute_stage
    import cpu_pkg::*;
(
    input  logic            clk,
    input  logic            reset,
    input  logic            stall,      // send a bubble into EX

    input  packet_t         iss,
    input  data_t           iss_a,
    input  data_t           iss_b,
    input  data_t           iss_d,
    input  logic [1:0][7:0] iss_target,
    input  logic [1:0][8:0] sel_a,
    input  logic [1:0][8:0] sel_b,
    input  logic [1:0][8:0] sel_d,

    input  data_t           mem_result, // forwarding sources
    input  data_t           load_data,
    input  data_t           wb_result,

    output packet_t         ex,
    output data_t           ex_result,  // ALU result or memory address
    output data_t           ex_store,   // data to store

    output logic            flush,
    output logic            flush_is_halt,
    output logic [7:0]      flush_pc,

    output logic [1:0]      executed,   // lanes that really execute
    output logic [1:0]      branched    // lanes that hold a branch or jump
);
    data_t      a, b, d, result;
    logic [1:0] is_branch, taken, halt;
    logic       leave0, leave1;         // the lane ends the straight-line code

    genvar j;
    generate
        for (j = 0; j < 2; j = j + 1) begin : lane
            forward_mux u_mux_a (.sel(sel_a[j]), .operand(iss_a[j]), .ex_result(ex_result),
                                 .mem_result(mem_result), .load_data(load_data),
                                 .wb_result(wb_result), .value(a[j]));
            forward_mux u_mux_b (.sel(sel_b[j]), .operand(iss_b[j]), .ex_result(ex_result),
                                 .mem_result(mem_result), .load_data(load_data),
                                 .wb_result(wb_result), .value(b[j]));
            forward_mux u_mux_d (.sel(sel_d[j]), .operand(iss_d[j]), .ex_result(ex_result),
                                 .mem_result(mem_result), .load_data(load_data),
                                 .wb_result(wb_result), .value(d[j]));

            alu         u_alu    (.op(iss[j].op), .a(a[j]), .b(b[j]), .result(result[j]));
            branch_unit u_branch (.op(iss[j].op), .d(d[j]), .a(a[j]),
                                  .is_branch(is_branch[j]), .taken(taken[j]));

            assign halt[j] = (iss[j].op == HALT);
        end
    endgenerate

    // A stalled packet has not executed yet, so it cannot flush
    assign leave0   = iss[0].valid && !stall && (taken[0] || halt[0]);
    assign leave1   = iss[1].valid && !stall && (taken[1] || halt[1]) && !leave0;
    assign executed = {iss[1].valid && !stall && !leave0, iss[0].valid && !stall};
    assign branched = executed & is_branch;

    assign flush         = leave0 || leave1;
    assign flush_is_halt = leave0 ? halt[0] : (leave1 && halt[1]);
    assign flush_pc      = leave0 ? iss_target[0] : iss_target[1];

    always @(posedge clk) begin
        if (reset || stall) begin
            ex        <= {EMPTY, EMPTY};
            ex_result <= 32'b0;
            ex_store  <= 32'b0;
        end
        else begin
            // Results are written even for a cancelled lane: valid guards them.
            // This keeps the slow branch decision out of the data path.
            ex          <= iss;
            ex[0].valid <= executed[0];
            ex[1].valid <= executed[1];
            ex_result   <= result;
            ex_store    <= d;
        end
    end
endmodule
