# 16-Bit 10-Stage, 2-Wide Superscalar RISC Processor

A 16-bit RISC processor written in SystemVerilog. It has a ten-stage pipeline and issues up to two instructions per cycle, in order. It handles data hazards with forwarding, stalls and packet splitting, and handles branches by flushing the pipeline.

| Result | Value |
| --- | --- |
| Best IPC (independent ALU code) | 1.90 |
| Mean IPC over seven benchmarks | 0.583 (geometric mean) |
| Maximum frequency | 96.34 MHz |
| Logic used | 1,337 of 56,480 ALMs (2%) |
| FPGA device | Cyclone V 5CGXFC7C7F23C8 |

## Folders

| Folder | Contents |
| --- | --- |
| `rtl/` | The processor, one file per component |
| `tb/` | Testbenches: `tb_cpu_superscalar_10stage.sv` (correctness) and `tb_benchmarks.sv` (performance) |
| `quartus/` | Quartus project `risc_processor.qpf`, its settings, and the clock constraint |
| `sim/` | Scripts for Questa and Icarus Verilog |
| `docs/` | `report.pdf`, `presentation.pdf`, and the LaTeX source in `docs/report/` |

### Source files in `rtl/`

| File | Stage | Purpose |
| --- | --- | --- |
| `cpu_superscalar_10stage.sv` | | Top level: connects everything below |
| `cpu_pkg.sv` | | Opcodes, the decoded-instruction type, shared functions. Compile this first |
| `instruction_memory.sv` | 1 | 256 packets of two instructions |
| `fetch_stage.sv` | 1–2 | Program counter; removes NOPs |
| `decoder.sv` | 3 | Turns one instruction into control signals |
| `decode_stage.sv` | 3 | Two decoders and the ID1 register |
| `split_stage.sv` | 4 | Splits a packet when the lanes conflict |
| `register_file.sv` | 5, 10 | Eight registers, six read ports, two write ports |
| `operand_stage.sv` | 5–7 | Carries operands; immediate and branch target |
| `hazard_unit.sv` | 6–7 | Load-use stall |
| `forward_select.sv` | 6–7 | Finds the newest source of one operand |
| `forwarding_unit.sv` | 6–7 | Six `forward_select` units and their registers |
| `forward_mux.sv` | 8 | Selects one operand value |
| `alu.sv` | 8 | Arithmetic and logic |
| `branch_unit.sv` | 8 | Decides whether a branch is taken |
| `execute_stage.sv` | 8 | Both lanes' multiplexers, ALUs and branch units; raises the flush |
| `data_memory.sv` | 9 | 256 words, one port per lane |
| `memory_stage.sv` | 9–10 | Memory control and write-back |
| `performance_counters.sv` | | Cycles, instructions, CPI, IPC; detects HALT |

## Run in Quartus

Made for Quartus Prime Lite 25.1. Keep the folder structure as it is, because the project uses relative paths.

1. Open `quartus/risc_processor.qpf`. The device, files, clock and testbenches are already set.
2. **Simulate:** run **Processing > Start > Start Analysis & Elaboration**, then **Tools > Run Simulation Tool > RTL Simulation**. If Questa asks whether to finish, click **No**.
3. **Fmax and area:** click **Start Compilation**, then open **Timing Analyzer > Slow 1100mV 85C Model > Fmax Summary**. Check the 0C model too, and quote the lower value.

If Questa does not start, set its folder in **Tools > Options > EDA Tool Options**, for example `C:\altera_lite\25.1std\questa_fse\win64\`. Keep the final backslash.

To simulate the correctness tests instead of the benchmarks, open **Assignments > Settings > EDA Tool Settings > Simulation** and choose `tb_cpu_superscalar_10stage` under **Compile test bench**.

Red timing entries mean the design did not reach the 100 MHz target. The Fmax value is still valid.

## Run in Questa directly

1. Choose **File > Change Directory** and select the `sim` folder.
2. In the Transcript window, type one of these:

```tcl
do run_questa.do
do run_questa.do tb_benchmarks
```

The first runs the correctness tests and the second runs the benchmarks. To see Fibonacci in the waveform, run the benchmarks and then type:

```tcl
wave zoom range 2171ns 4725ns
```

`u_dmem/mem` fills with 0, 1, 1, 2, 3, 5 and so on, and `redirect` goes high at each flush.

## Run in Icarus Verilog

With version 12, from the project folder:

```sh
sh sim/run_icarus.sh
```

Expected results:

```
PASSED: 84350 checks, 0 errors        (correctness tests)

Geometric mean IPC: 0.583             (benchmarks)
PASSED (0 errors)
```

Both testbenches accept `+vcd` to save waveforms. The benchmarks accept `+seed=N` for different data, and the correctness tests accept `+trace` to print pipeline activity. For example, `sh sim/run_icarus.sh +vcd`.

## How it works

### Pipeline

| Stage | Name | Work done |
| --- | --- | --- |
| 1 | IF1 | Fetch a packet of two instructions |
| 2 | IF2 | Remove NOPs and unused opcodes |
| 3 | ID1 | Decode |
| 4 | ID2 | Split the packet if the two lanes conflict |
| 5 | RR1 | Read registers |
| 6 | RR2 | Pick up results arriving from write-back |
| 7 | ISS | Hold operands and forwarding choices; stall for loads |
| 8 | EX | Forward, compute, and decide branches |
| 9 | MEM | Load or store |
| 10 | WB | Write registers |

Lane 0 holds the older instruction of each packet, and lane 1 the younger one.

### Hazards

| Situation | Action | Cost |
| --- | --- | --- |
| Next packet needs an ALU result | Forward from EX, MEM or WB | 0 cycles |
| Next packet needs a value being loaded | Stall | 1 cycle |
| Lane 1 depends on lane 0, or a store is paired with a load | Split the packet | 1 cycle |
| Branch not taken | Continue | 0 cycles |
| Branch taken, or `JMP` | Flush stages 1 to 7 | 7 cycles |

**Total cycles = packets + stalls + splits + 7 × taken branches + 10**

## Instruction set

There are eight 16-bit registers, and `r0` is always zero.

| Bits | 15–12 | 11–9 | 8–6 | 5–3 | 2–0 |
| --- | --- | --- | --- | --- | --- |
| Register format | opcode | rd | rs1 | rs2 | unused |
| Immediate format | opcode | rd | rs1 | imm (bits 5–0) | |

| Opcode | Instruction | Operation |
| --- | --- | --- |
| 0 | `ADD rd, rs1, rs2` | rd = rs1 + rs2 |
| 1 | `SUB rd, rs1, rs2` | rd = rs1 - rs2 |
| 2 | `AND rd, rs1, rs2` | rd = rs1 & rs2 |
| 3 | `OR rd, rs1, rs2` | rd = rs1 \| rs2 |
| 4 | `XOR rd, rs1, rs2` | rd = rs1 ^ rs2 |
| 5 | `ADDI rd, rs1, imm` | rd = rs1 + imm |
| 6 | `BEQ rd, rs1, imm` | if rd == rs1, pc = pc + imm |
| 7 | `BNE rd, rs1, imm` | if rd != rs1, pc = pc + imm |
| 8 | `BLT rd, rs1, imm` | if rd < rs1 (signed), pc = pc + imm |
| 9 | `JMP addr` | pc = addr (bits 7–0) |
| A | `HALT` | Stop the program and freeze the counters |
| D | `LD rd, imm(rs1)` | rd = mem[rs1 + imm] |
| E | `ST rd, imm(rs1)` | mem[rs1 + imm] = rd |
| F | `NOP` | Do nothing |

- `imm` is signed, from -32 to 31.
- The program counter counts **packets**, not instructions. A branch offset is relative to the packet that holds the branch.
- Data memory has 256 words, so only the low 8 bits of an address are used.
- Opcodes B and C are unused and act as `NOP`.

## Write your own program

Both testbenches have a small assembler. `pkt(lane0, lane1)` adds one packet, `R(...)` builds register instructions, `I(...)` builds immediate ones, and `J(...)` builds a jump. This is the Fibonacci program from `tb_benchmarks.sv`, which stores 25 terms:

```systemverilog
pkt(I(ADDI,1,0,0), I(ADDI,2,0,1));      // 0: r1 = F(0) ; r2 = F(1)
pkt(I(ADDI,3,0,0), I(ADDI,4,0,N_FIB));  // 1: r3 = i ; r4 = n
pkt(I(ST,1,3,0),   R(ADD,5,1,2));       // 2: mem[i] = r1 ; r5 = r1 + r2
pkt(R(ADD,1,2,0),  I(ADDI,3,3,1));      // 3: r1 = r2 ; i++
pkt(R(ADD,2,5,0),  I(BNE,3,4,-2));      // 4: r2 = r5 ; loop to packet 2
pkt(HLT, NOP);
```

To add a benchmark, copy one of the `bench_...` tasks, put the expected memory contents in `want[]`, call the new task from the main `initial` block, and increase `NUM_BENCH` by one. End every program with `HLT`.

## Ports

| Port | Direction | Purpose |
| --- | --- | --- |
| `clk`, `reset` | in | Clock, and synchronous active-high reset |
| `prog_we`, `prog_addr[7:0]`, `prog_data[31:0]` | in | Write one packet, `{lane 1, lane 0}`, to instruction memory. Hold `reset` high while loading |
| `dbg_addr[7:0]` | in | Data memory address to read |
| `dbg_data[15:0]` | out | Data at that address, one clock later. Valid only after `cpu_halted` is high |
| `cpu_halted` | out | High when the program has finished |

## Benchmark results

| Benchmark | What it stresses | Cycles | Instructions | CPI | IPC |
| --- | --- | --- | --- | --- | --- |
| ALU peak | Best possible IPC | 211 | 401 | 0.53 | 1.90 |
| Vector add | Two loads at once | 359 | 263 | 1.37 | 0.73 |
| Fibonacci | Forwarding chain | 256 | 155 | 1.65 | 0.61 |
| Bubble sort | Data-dependent branches | 1777 | 764 | 2.33 | 0.43 |
| Prefix sum | Splits and stalls | 365 | 153 | 2.39 | 0.42 |
| Linked list | Load-use stalls | 246 | 99 | 2.48 | 0.40 |
| GCD | Very frequent branches | 750 | 280 | 2.68 | 0.37 |

Branch flushes take 66% of all cycles.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Quartus: `Top-level design entity is undefined` | Set the top-level entity to `cpu_superscalar_10stage` |
| Quartus: `cpu_pkg` is not found or not declared | Keep `cpu_pkg.sv` first in the file list |
| Questa: licence error | Set `LM_LICENSE_FILE` to the full path of your licence file and restart |
| Questa: signals missing from the waveform | Start with `vsim -voptargs=+acc work.tb_benchmarks` |

## Limitations and future work

- There is no branch prediction, so every taken branch costs seven cycles.
- There are no caches, function calls, shifts or multiply.
- The design has been simulated and timed in Quartus, but not yet run on a board.

## Author

Dhairyansh Paliwal, B.Tech. Engineering Physics, IIT Bombay. Supervised Learning Project, Autumn 2026, guided by Prof. Virendra Singh, Department of Electrical Engineering.

An AI assistant, Claude (Anthropic), was used for help with coding and simulation.
