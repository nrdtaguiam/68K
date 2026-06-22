# Microcoded CISC Core (m68k_microcoded_core)

A 16/32-bit microcoded CISC microarchitecture and physical layout automation project implementing a subset of the Motorola 68000 (M68K) instruction set, concurrent 16-bit Address ALUs for 32-bit address generation, and a floorplanned GDSII/DEF layout pipeline.

---

## 🚀 Key Architectural Details

### 1. Microcoded Control Unit (RTL)
- **Instruction Pre-Fetch Register**: Explicit `ir` register captures 16-bit instruction words from the memory bus.
- **Microcode ROM**: Contains wide control words mapping `ir` opcodes to specific multi-cycle datapath gates, registers, and ALU operations.
- **Microprogram Counter (uPC)**: An 8-bit state register that sequences micro-operations. It boots to `0x00` (fetch), branches to decoded microprogram lookup entry points (e.g. `0x10` for `MOVE.L`, `0x20` for `ADD.W`), and loops until the instruction's execution sequence asserts the end of instruction strobe (`ctrl_end_of_inst = 1`).

### 2. Multi-ALU Datapath
- **General Purpose Registers**: Eight 32-bit Data registers (`D0-D7`) and eight 32-bit Address registers (`A0-A7`) mapped to standard cell flip-flops.
- **Parallel Execution Units**:
  - **16-bit Data ALU**: Processes standard arithmetic (addition, subtraction) and bitwise operations on data registers (`D0-D7`).
  - **Two Parallel 16-bit Address ALUs**: Form a 32-bit Address Generation Unit (AGU). The lower Address ALU computes the lower 16 bits, and the upper Address ALU processes the upper 16 bits (propagating the carry-out from the lower half). This mirrors the concurrent memory-cycle address calculations of the original 68000.

---

## 📁 Repository Structure

```text
m68k_microcoded_core/
├── src/
│   └── m68k_core.v           # Pre-fetch, microcode ROM, uPC FSM, register files, and concurrent ALUs
├── tb/
│   └── tb_m68k.v             # Verification Testbench (feeds binary stream, checks D0/D1 and dumps VCD)
├── layout/
│   ├── floorplan_m68k.cfg    # Floorplanning constraints (ROM at top, register clusters below)
│   ├── synth_m68k.ys         # Yosys synthesis execution script
│   ├── sky130.lyp            # KLayout layer properties file (colors and styling)
│   ├── sky130_fd_sc_hd__tt_025C_1v80.lib # Mock Sky130 PDK Liberty library
│   └── generate_m68k_layout.py # Placer (placing ROM at top, registers below) & Metal 2 bus router
├── Makefile                  # Cross-environment automation Makefile (WSL integration)
├── view_m68k_layout.bat      # Launches Windows KLayout with GDS and LYP layers
└── README.md                 # This documentation file
```

---

## 🛠 Compilation, Simulation, and Layout

### 1. Run Complete Pipeline (Simulation + Synthesis + Layout)
From the project root `m68k_microcoded_core` on the Windows Host or inside WSL, run:
```cmd
wsl make
```

### 2. Run Simulation Separately
Compiles the RTL, runs the verification testbench, and outputs the VCD waveform file:
```cmd
wsl make sim
```
This produces `simulation.vcd` which tracks the microprogram counter stepping through micro-routines.

### 3. Run Synthesis Separately
Synthesizes the design to standard cells and produces a gate-level netlist `synth_output_m68k.v`:
```cmd
wsl make synth
```

### 4. Run Layout Automation Separately
Places and routes the gate-level netlist based on the memory block and column constraints:
```cmd
wsl make layout
```
This produces `layout/m68k_core.gds` (GDSII layout file) and `layout/m68k_core.def` (DEF physical placements file).

---

## 🎨 Layout Visualization (Windows KLayout)

To inspect the physical layout, standard cell blocks, and vertical routing buses from the global Windows host:
1. Double-click `view_m68k_layout.bat` or run:
   ```cmd
   view_m68k_layout.bat
   ```
2. This launches KLayout, loads `layout/m68k_core.gds`, and applies the custom layer styling defined in `layout/sky130.lyp`.
