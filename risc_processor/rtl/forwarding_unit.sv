`timescale 1ns/1ps

// ============================================================================
// forwarding_unit: chooses the source of all six operands (three per lane)
// and registers the choice, so EX only has to select the value.
// ============================================================================
module forwarding_unit
    import cpu_pkg::*;
(
    input  logic            clk,
    input  logic            reset,
    input  logic            stall,
    input  packet_t         rr2,
    input  packet_t         iss,
    input  packet_t         ex,
    input  packet_t         mem,
    output logic [1:0][8:0] sel_a,      // rs1
    output logic [1:0][8:0] sel_b,      // rs2
    output logic [1:0][8:0] sel_d       // rd as a source
);
    // The packet that will be in ISS next cycle
    packet_t         next;
    logic [1:0][8:0] next_a, next_b, next_d;

    assign next = stall ? iss : rr2;

    genvar j;
    generate
        for (j = 0; j < 2; j = j + 1) begin : lane
            forward_select u_a (.source(next[j].rs1), .used(next[j].uses_a),
                                .advancing(!stall), .iss(iss), .ex(ex), .mem(mem),
                                .sel(next_a[j]));
            forward_select u_b (.source(next[j].rs2), .used(next[j].uses_b),
                                .advancing(!stall), .iss(iss), .ex(ex), .mem(mem),
                                .sel(next_b[j]));
            forward_select u_d (.source(next[j].rd),  .used(next[j].reads_rd),
                                .advancing(!stall), .iss(iss), .ex(ex), .mem(mem),
                                .sel(next_d[j]));
        end
    endgenerate

    always @(posedge clk) begin
        if (reset) begin
            sel_a <= {9'h100, 9'h100};
            sel_b <= {9'h100, 9'h100};
            sel_d <= {9'h100, 9'h100};
        end
        else begin
            sel_a <= next_a;
            sel_b <= next_b;
            sel_d <= next_d;
        end
    end
endmodule
