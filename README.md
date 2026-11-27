# 16-Bit 10-Stage, 2-Wide Hyperpipelined RISC Processor

A synthesizable Verilog implementation of a 16-bit, 10-stage, dual-lane in-order hyperpipelined RISC processor targeting Intel Cyclone V FPGAs. Designed to maximize operating frequency ($F_{\max}$) through fine-grained pipeline partitioning while resolving data and memory ordering hazards dynamically in hardware.

---

## Key Features

- **10-Stage Hyperpipelined Datapath:** Decouples instruction fetch, decode, dependency resolution, operand read, issue, execution, memory access, and write-back into balanced stages to minimize critical path delay.
- **2-Wide Dual-Lane Execution:** Fetches, decodes, and executes up to two 16-bit instructions per clock cycle across parallel execution lanes (Lane 0 and Lane 1).
- **Custom 16-Bit RISC ISA:** Supports arithmetic, logical, immediate, and load/store operations across an 8-register architectural file (`r0`–`r7`, with `r0` hardwired to `0`).
- **Dynamic Hazard Resolution:**
  - **Intra-Packet Splitting (`Stage 4 - ID2`):** Detects Read-After-Write (RAW) dependencies and Store-to-Load ordering conflicts within the same instruction pair, dynamically splitting Lane 1 into a dedicated buffer (`split_pending`) for the next cycle.
  - **Multi-Stage Forwarding Network (`Stage 8 - EX`):** Resolves inter-instruction RAW hazards without stalling using priority forwarding (`EX > MEM > WB`, prioritizing Lane 1 over Lane 0).
  - **Write-Back Register Bypass (`Stages 5–7`):** Forwards retiring results from Stage 10 (`WB`) directly into operand latches during register reads and pipeline holds.
  - **Load-Use Hazard Gate (`Stage 7 - ISS`):** Inserts a single-cycle bubble into `EX` while freezing front-end stages (`IF1`–`ISS`) when a consumer depends on an in-flight `LD` instruction.
- **Built-in Hardware Performance Counters:** Tracks total cycles, retired instructions, stall cycles, packet splits, and forwarding events for accurate CPI/IPC profiling.

---

## Pipeline Architecture

| Stage | Name | Description |
| :--- | :--- | :--- |
| **1** | **IF1** | Dual instruction fetch from separate instruction memories (`imemA` and `imemB`) and Program Counter (`pc`) increment. |
| **2** | **IF2** | Fetch alignment buffer decoupling instruction memory read latency from decode logic. |
| **3** | **ID1** | Opcode extraction, register field decoding (`rd`, `rs1`, `rs2`), 6-bit immediate sign extension, and control signal generation. |
| **4** | **ID2** | Intra-packet dependency check; splits conflicting Lane 1 instructions into `split_pending` while allowing Lane 0 to proceed. |
| **5** | **RR1** | Architectural register file read (`registers[0:7]`) with concurrent Write-Back (`WB`) bypass support. |
| **6** | **RR2** | Operand bypass and alignment stage; refreshes operands against newly committing instructions in Stage 10. |
| **7** | **ISS** | Pre-execution issue buffer and Load-Use hazard gate (`hazard_stall`); maintains operand coherence during stalls. |
| **8** | **EX** | Multi-stage operand forwarding network, 16-bit ALU execution, and effective memory address calculation. |
| **9** | **MEM** | Direct data memory (`dmem`) read/write stage immediately following `EX` with zero intermediate buffer latency. |
| **10** | **WB** | Commits valid non-`r0` results to the architectural register file and updates hardware performance counters. |

---

## Instruction Set Architecture (16-Bit ISA)

All instructions are 16 bits wide with a 4-bit opcode (`[15:12]`), 3-bit destination register `rd` (`[11:9]`), 3-bit source register `rs1` (`[8:6]`), and either a 3-bit source register `rs2` (`[5:3]`) or a 6-bit signed immediate (`[5:0]`).

| Mnemonic | Opcode (`[15:12]`) | Format | Operation |
| :--- | :---: | :--- | :--- |
| `ADD` | `4'h0` | `ADD rd, rs1, rs2` | `rd = rs1 + rs2` |
| `SUB` | `4'h1` | `SUB rd, rs1, rs2` | `rd = rs1 - rs2` |
| `AND` | `4'h2` | `AND rd, rs1, rs2` | `rd = rs1 & rs2` |
| `OR` | `4'h3` | `OR rd, rs1, rs2` | `rd = rs1 \| rs2` |
| `XOR` | `4'h4` | `XOR rd, rs1, rs2` | `rd = rs1 ^ rs2` |
| `ADDI` | `4'h5` | `ADDI rd, rs1, imm6` | `rd = rs1 + sext(imm6)` |
| `LD` | `4'hD` | `LD rd, [rs1 + imm6]` | `rd = dmem[rs1 + sext(imm6)]` |
| `ST` | `4'hE` | `ST rd, [rs1 + imm6]` | `dmem[rs1 + sext(imm6)] = rd` |
| `NOP` | `4'hF` | `NOP` | No operation (`16'hF000`) |

---

## Synthesis & Simulation Results

Synthesized and verified using **Intel Quartus Prime 25.1std.0 (Lite Edition)** targeting a **Cyclone V (`5CGXFC7C7F23C8`)** FPGA:

| Metric | Value |
| :--- | :--- |
| **Maximum Clock Frequency ($F_{\max}$)** | `111.61 MHz` |
| **Instructions Per Cycle (IPC)** | `1.25` (on dependency-heavy benchmark sequence) |
| **Logic Utilization (ALMs)** | `2,496 / 56,480` (`4%`) |
| **Total Registers** | `4,634` |
| **Total I/O Pins** | `50 / 268` (`19%`) |
| **DSP / Block Memory / PLLs** | `0` (100% logic/register-based RTL implementation) |

---

## Repository Structure

```text
├── others/
    ├──Decoder
    ├──register-read
    ├──instruction-memory
    └──16bit_ALU
├── rtl/
│   └── cpu_superscalar_10stage.v   # Top-level 10-stage, 2-wide RISC processor RTL
├── docs/
│   ├── presentation.pptx           # 12-slide project presentation
│   ├── technical_report.tex        # LaTeX technical documentation
│   └── rtl_schematic.png           # Quartus Prime synthesized RTL viewer diagram
└── README.md
