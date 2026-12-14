# GPU-Style L1-L2 Cache Hierarchy with MSHR

A synthesizable **SystemVerilog RTL** implementation of a GPU-style non-blocking L1–L2 cache hierarchy featuring **warp memory coalescing**, **Miss Status Handling Registers (MSHRs)** for hit-under-miss and miss-under-miss parallelism, a **multi-SM crossbar interconnect**, and a **shared banked write-back L2 cache**, verified using **Xilinx Vivado Simulator (`xvlog` / `xelab` / `xsim`)**.

## Architecture Overview

```text
  +--------------------+        +--------------------+
  |   SM 0 (Warp Req)  |        |   SM 1 (Warp Req)  |
  +---------+----------+        +---------+----------+
            |                             |
            v                             v
  +--------------------+        +--------------------+
  |  Warp Coalescer 0  |        |  Warp Coalescer 1  |
  +---------+----------+        +---------+----------+
            |                             |
            v                             v
  +--------------------+        +--------------------+
  | Non-Blocking L1 $  |        | Non-Blocking L1 $  |
  |  + 8-Entry MSHR    |        |  + 8-Entry MSHR    |
  | (Write-Through)    |        | (Write-Through)    |
  +---------+----------+        +---------+----------+
            |                             |
            +-------------+---------------+
                          |
                          v
            +---------------------------+
            |   SM <-> L2 Bank Crossbar |
            +-------------+-------------+
                          |
            +-------------+-------------+
            |                           |
            v                           v
  +-------------------+       +-------------------+
  |  L2 Cache Bank 0  |       |  L2 Cache Bank 1  |
  | (Write-Back+MSHR) |       | (Write-Back+MSHR) |
  +---------+---------+       +---------+---------+
            |                           |
            +-------------+-------------+
                          |
                          v
            +---------------------------+
            |   Backing DRAM Model      |
            | (Configurable Latency)    |
            +---------------------------+
```

## Key Features
- **Warp Memory Coalescer**: Merges per-thread lane requests within a warp targeting the same 64-byte cache line into a single transaction with byte-enable masks.
- **Non-Blocking L1 Data Cache + MSHR**:
  - 4 KB, 4-way set-associative, 64-byte cache lines, PLRU replacement.
  - **Hit-under-miss** and **miss-under-miss** via an 8-entry primary MSHR file with up to 4 secondary merged sub-requests per line.
  - GPU-style **Write-Through, Write-No-Allocate** L1 policy (local hit update + forward to L2) to avoid cross-SM coherence complexity, plus explicit L1 invalidation support.
- **SM-to-L2 Crossbar & Banked L2 Cache**:
  - 2-bank (parameterizable) shared 16 KB, 4-way set-associative **Write-Back, Write-Allocate** L2 cache.
  - Dirty eviction writeback buffer + L2 MSHR tracking.
- **Performance Counters**: Tracks L1 hits, L1 misses, secondary MSHR merges, warp coalesced ratio, L2 hits/misses, and total stall cycles.

## Repository Structure
- `rtl/` — Synthesizable SystemVerilog RTL modules
- `tb/` — Self-checking SystemVerilog testbenches
- `sim/` — Simulation outputs and waveforms (git-ignored)
- `scripts/` — Vivado CLI (`xvlog`/`xelab`/`xsim`) automation scripts
- `docs/` — Detailed hardware specification and interface contracts

## Build Roadmap
- [x] **Milestone 0**: Project structure, architecture spec, and Vivado CLI simulation setup
- [ ] **Milestone 1**: Shared package & types (`rtl/cache_pkg.sv`)
- [ ] **Milestone 2**: Variable-latency DRAM behavioral model (`rtl/dram_model.sv`)
- [ ] **Milestone 3**: MSHR module (`rtl/l1_mshr.sv`)
- [ ] **Milestone 4**: Non-blocking L1 Data Cache (`rtl/l1_cache.sv`)
- [ ] **Milestone 5**: Warp Memory Coalescer (`rtl/warp_coalescer.sv`)
- [ ] **Milestone 6**: Crossbar & Banked L2 Cache (`rtl/l2_crossbar.sv`, `rtl/l2_bank.sv`)
- [ ] **Milestone 7**: Top-level Multi-SM integration, stress tests & performance analysis (`rtl/gpu_cache_top.sv`)

## Running Simulations (Vivado 2024.1)
```powershell
.\scripts\run_sim.ps1 -TopTb tb_dram_model -Sources @("rtl/cache_pkg.sv", "rtl/dram_model.sv", "tb/tb_dram_model.sv")
```
