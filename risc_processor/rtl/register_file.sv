`timescale 1ns/1ps

// ============================================================================
// register_file: eight 16-bit registers, six read ports, two write ports
// Reads see a value that is being written back in the same cycle.
// ============================================================================
module register_file
    import cpu_pkg::*;
(
    input  logic    clk,
    input  logic    reset,

    input  packet_t read,               // instructions whose operands are read
    output data_t   value_a,            // rs1
    output data_t   value_b,            // rs2
    output data_t   value_d,            // rd, for stores and branches

    input  packet_t wb,
    input  data_t   wb_result
);
    logic [15:0] regs [0:7];

    assign value_a[0] = wb_bypass(read[0].rs1, regs[read[0].rs1], wb, wb_result);
    assign value_a[1] = wb_bypass(read[1].rs1, regs[read[1].rs1], wb, wb_result);
    assign value_b[0] = wb_bypass(read[0].rs2, regs[read[0].rs2], wb, wb_result);
    assign value_b[1] = wb_bypass(read[1].rs2, regs[read[1].rs2], wb, wb_result);
    assign value_d[0] = wb_bypass(read[0].rd,  regs[read[0].rd],  wb, wb_result);
    assign value_d[1] = wb_bypass(read[1].rd,  regs[read[1].rd],  wb, wb_result);

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1)
                regs[i] <= 16'b0;
        end
        else begin
            // Lane 1 is written second, so it wins if both write one register
            if (wb[0].valid && wb[0].writes_rd && (wb[0].rd != 3'd0))
                regs[wb[0].rd] <= wb_result[0];
            if (wb[1].valid && wb[1].writes_rd && (wb[1].rd != 3'd0))
                regs[wb[1].rd] <= wb_result[1];
        end
    end
endmodule
