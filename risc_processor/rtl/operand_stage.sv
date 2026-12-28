`timescale 1ns/1ps

// ============================================================================
// operand_stage: Stage 5 (RR1), Stage 6 (RR2) and Stage 7 (ISS)
//
// Carries each instruction with its operands. In every stage the operands also
// pick up results that are being written back, so they never go stale, even
// while a stall holds them. Moving into ISS, the immediate replaces operand B
// where needed and the branch target is worked out.
// ============================================================================
module operand_stage
    import cpu_pkg::*;
(
    input  logic            clk,
    input  logic            reset,
    input  logic            stall,
    input  logic            flush,

    input  packet_t         id2,
    input  logic [7:0]      id2_pc,
    input  logic            id2_second_half,
    input  data_t           reg_a,      // values read from the register file
    input  data_t           reg_b,
    input  data_t           reg_d,

    input  packet_t         wb,
    input  data_t           wb_result,

    output packet_t         rr2,        // needed by the hazard and forwarding units
    output packet_t         iss,
    output data_t           iss_a,
    output data_t           iss_b,
    output data_t           iss_d,
    output logic [1:0][7:0] iss_target, // branch or jump target of each lane
    output logic            iss_second_half
);
    packet_t    rr1;
    data_t      rr1_a, rr1_b, rr1_d;
    data_t      rr2_a, rr2_b, rr2_d;
    logic [7:0] rr1_pc, rr2_pc;
    logic       rr1_second_half, rr2_second_half;

    integer j;
    always @(posedge clk) begin
        if (reset) begin
            rr1 <= {EMPTY, EMPTY};
            rr2 <= {EMPTY, EMPTY};
            iss <= {EMPTY, EMPTY};
            rr1_a <= 32'b0;  rr1_b <= 32'b0;  rr1_d <= 32'b0;
            rr2_a <= 32'b0;  rr2_b <= 32'b0;  rr2_d <= 32'b0;
            iss_a <= 32'b0;  iss_b <= 32'b0;  iss_d <= 32'b0;
            rr1_pc          <= 8'd0;
            rr2_pc          <= 8'd0;
            iss_target      <= 16'b0;
            rr1_second_half <= 1'b0;
            rr2_second_half <= 1'b0;
            iss_second_half <= 1'b0;
        end
        else begin
            for (j = 0; j < 2; j = j + 1) begin
                if (stall) begin
                    // Hold, but keep the operands up to date
                    rr1_a[j] <= wb_bypass(rr1[j].rs1, rr1_a[j], wb, wb_result);
                    rr1_b[j] <= wb_bypass(rr1[j].rs2, rr1_b[j], wb, wb_result);
                    rr1_d[j] <= wb_bypass(rr1[j].rd,  rr1_d[j], wb, wb_result);
                    rr2_a[j] <= wb_bypass(rr2[j].rs1, rr2_a[j], wb, wb_result);
                    rr2_b[j] <= wb_bypass(rr2[j].rs2, rr2_b[j], wb, wb_result);
                    rr2_d[j] <= wb_bypass(rr2[j].rd,  rr2_d[j], wb, wb_result);
                    iss_a[j] <= wb_bypass(iss[j].rs1, iss_a[j], wb, wb_result);
                    if (iss[j].uses_b)
                        iss_b[j] <= wb_bypass(iss[j].rs2, iss_b[j], wb, wb_result);
                    iss_d[j] <= wb_bypass(iss[j].rd,  iss_d[j], wb, wb_result);
                end
                else begin
                    // Stage 5: RR1, values from the register file
                    rr1_a[j] <= reg_a[j];
                    rr1_b[j] <= reg_b[j];
                    rr1_d[j] <= reg_d[j];

                    // Stage 6: RR2
                    rr2_a[j] <= wb_bypass(rr1[j].rs1, rr1_a[j], wb, wb_result);
                    rr2_b[j] <= wb_bypass(rr1[j].rs2, rr1_b[j], wb, wb_result);
                    rr2_d[j] <= wb_bypass(rr1[j].rd,  rr1_d[j], wb, wb_result);

                    // Stage 7: ISS
                    iss_a[j] <= wb_bypass(rr2[j].rs1, rr2_a[j], wb, wb_result);
                    iss_b[j] <= rr2[j].uses_b
                              ? wb_bypass(rr2[j].rs2, rr2_b[j], wb, wb_result)
                              : rr2[j].imm;
                    iss_d[j] <= wb_bypass(rr2[j].rd,  rr2_d[j], wb, wb_result);
                    iss_target[j] <= (rr2[j].op == JMP) ? rr2[j].inst[7:0]
                                                        : rr2_pc + rr2[j].imm[7:0];
                end
            end

            if (!stall) begin
                rr1 <= id2;  rr1_pc <= id2_pc;  rr1_second_half <= id2_second_half;
                rr2 <= rr1;  rr2_pc <= rr1_pc;  rr2_second_half <= rr1_second_half;
                iss <= rr2;                     iss_second_half <= rr2_second_half;
            end

            if (flush) begin
                rr1[0].valid <= 1'b0;
                rr1[1].valid <= 1'b0;
                rr2[0].valid <= 1'b0;
                rr2[1].valid <= 1'b0;
                iss[0].valid <= 1'b0;
                iss[1].valid <= 1'b0;
            end
        end
    end
endmodule
