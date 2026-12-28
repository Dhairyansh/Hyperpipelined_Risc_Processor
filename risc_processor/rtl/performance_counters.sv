`timescale 1ns/1ps

// ============================================================================
// performance_counters: cycle, instruction and event counts, CPI and IPC
// Also detects the end of the program: halted goes high when HALT retires,
// and the counters then stop.
// ============================================================================
module performance_counters
    import cpu_pkg::*;
(
    input  logic            clk,
    input  logic            reset,
    input  packet_t         wb,
    input  logic            stall,
    input  logic            flush,
    input  logic            flush_is_halt,
    input  logic            iss_second_half,
    input  logic [1:0]      executed,
    input  logic [1:0]      branched,
    input  logic [1:0][8:0] sel_a,
    input  logic [1:0][8:0] sel_b,
    input  logic [1:0][8:0] sel_d,
    output logic            halted
);
    integer cycle_count;
    integer retired_count;
    integer stall_count;
    integer split_count;        // only splits that really execute
    integer forwarding_count;
    integer branch_count;       // branches and jumps executed
    integer flush_count;        // of those, how many were taken

    integer next_cycles, next_retired;

    // synthesis translate_off
    real CPI;
    real IPC;
    // synthesis translate_on

    // Operands forwarded in one lane (select bit 8 means "not forwarded")
    logic [2:0] fwd0, fwd1;
    assign fwd0 = executed[0] ? {2'b0, !sel_a[0][8]} + {2'b0, !sel_b[0][8]}
                              + {2'b0, !sel_d[0][8]} : 3'd0;
    assign fwd1 = executed[1] ? {2'b0, !sel_a[1][8]} + {2'b0, !sel_b[1][8]}
                              + {2'b0, !sel_d[1][8]} : 3'd0;

    always @(posedge clk) begin
        if (reset) begin
            halted           <= 1'b0;
            cycle_count      <= 0;
            retired_count    <= 0;
            stall_count      <= 0;
            split_count      <= 0;
            forwarding_count <= 0;
            branch_count     <= 0;
            flush_count      <= 0;
            // synthesis translate_off
            CPI              <= 0.0;
            IPC              <= 0.0;
            // synthesis translate_on
        end
        else if (!halted) begin
            next_cycles  = cycle_count + 1;
            next_retired = retired_count + wb[0].valid + wb[1].valid;

            cycle_count      <= next_cycles;
            retired_count    <= next_retired;
            stall_count      <= stall_count + stall;
            split_count      <= split_count + (iss_second_half && executed[0]);
            forwarding_count <= forwarding_count + fwd0 + fwd1;
            branch_count     <= branch_count + branched[0] + branched[1];
            flush_count      <= flush_count + (flush && !flush_is_halt);

            // synthesis translate_off
            if (next_retired > 0) begin
                CPI <= (next_cycles * 1.0) / next_retired;
                IPC <= (next_retired * 1.0) / next_cycles;
            end
            // synthesis translate_on

            // This is the last cycle counted
            if ((wb[0].valid && (wb[0].op == HALT)) ||
                (wb[1].valid && (wb[1].op == HALT)))
                halted <= 1'b1;
        end
    end
endmodule
