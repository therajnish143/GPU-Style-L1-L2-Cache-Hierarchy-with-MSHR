# Architecture Specification: GPU-Style L1-L2 Cache Hierarchy with MSHR

This document defines the exact parameters, address breakdown, interfaces, and microarchitectural behavior for every module we will build.

---

## 1. Global Design Parameters

| Parameter | Default Value | Notes |
|---|---|---|
| `ADDR_WIDTH` | 32 | Byte-addressed 32-bit physical address |
| `DATA_WIDTH` | 32 | Per-thread/word width (4 bytes) |
| `LINE_BYTES` | 64 | 64-byte cache line (16 x 32-bit words = 512 bits) |
| `LINE_BITS` | 512 | `LINE_BYTES * 8` |
| `OFFSET_BITS` | 6 | `log2(LINE_BYTES)` -> `addr[5:0]` |
| `NUM_SM` | 2 | Number of Streaming Multiprocessor L1 clients |
| `WARP_LANES` | 4 | Active memory lanes per warp request (parameterizable to 8/16) |

### L1 Data Cache Parameters (Per SM)
| Parameter | Value | Calculation |
|---|---|---|
| Capacity | 4 KB | `16 sets * 4 ways * 64 B` |
| `L1_WAYS` | 4 | 4-way set-associative |
| `L1_SETS` | 16 | `L1_INDEX_BITS = 4` (`addr[9:6]`) |
| `L1_TAG_BITS` | 22 | `addr[31:10]` |
| Replacement | Tree-PLRU | 3-bit PLRU state per set |
| Write Policy | Write-Through, Write-No-Allocate | Updates L1 line on write hit, forwards every write to L2 |
| `L1_MSHR_ENTRIES` | 8 | Primary outstanding line misses |
| `L1_MSHR_SUBREQ` | 4 | Max merged secondary requests per primary MSHR entry |

### Shared Banked L2 Cache Parameters
| Parameter | Value | Calculation |
|---|---|---|
| `NUM_L2_BANKS` | 2 | Bank select bit = `addr[6]` (`L2_BANK_BITS = 1`) |
| Total Capacity | 16 KB | 8 KB per bank |
| Per-Bank Geometry | 32 sets x 4 ways x 64 B | `L2_INDEX_BITS = 5` (`addr[11:7]`) |
| `L2_TAG_BITS` | 20 | `addr[31:12]` |
| Replacement | Tree-PLRU | 3-bit PLRU state per set |
| Write Policy | Write-Back, Write-Allocate | Dirty lines written back to DRAM on eviction |
| `L2_MSHR_ENTRIES` | 8 | Pending L2->DRAM line fills per bank |

---

## 2. Address Bit Breakdown

```text
31                 10 9      6 5        0
+--------------------+--------+----------+
|     L1 Tag (22)    | L1 Idx |  Offset  |   <-- L1 Address View
+--------------------+--------+----------+

31              12 11     7  6 5        0
+-----------------+--------+--+----------+
|   L2 Tag (20)   | L2 Idx |Bk|  Offset  |   <-- L2 Banked Address View
+-----------------+--------+--+----------+
```

- **Line Address** (`LINE_ADDR_WIDTH = 26`): `addr[31:6]` uniquely identifies a 64-byte cache line across the whole system.
- **Word Offset** within a cache line: `addr[5:2]` selects one of the 16 32-bit words (`0..15`).
- **Byte Offset** within a word: `addr[1:0]`.

---

## 3. GPU Consistency & Write-Through Rationale

In a multi-SM GPU, L1 data caches are private to each SM and typically do **not** run MESI snooping coherence across SMs.
- **Reads**: Checked in local L1. On hit -> return word(s) in 1 cycle. On miss -> allocate or merge into L1 MSHR and issue line fill to L2.
- **Writes**:
  - **Write Hit in L1**: Update the target bytes in the L1 line (using `byte_en`) AND forward the write to L2 (write-through).
  - **Write Miss in L1**: Do **not** allocate a line in L1 (write-no-allocate); forward the write directly to L2.
  - **L1 Invalidate**: `l1_flush_invalidate` clears all L1 valid bits (modeling GPU kernel/barrier L1 invalidation).
- **L2 Cache**: Acts as the **point of coherence** for global memory across all SMs, using **Write-Back + Write-Allocate** with dirty bit tracking and an eviction writeback path to DRAM.

---

## 4. Module Interfaces & Handshake Conventions

All inter-module links use clean **ready/valid** (`req_valid` / `req_ready`, `resp_valid` / `resp_ready`) synchronous handshakes on `posedge clk` with active-low synchronous or asynchronous reset (`rst_n`).

### Transaction Metadata (`mem_req_t` / `mem_resp_t`)
- `sm_id` (`$clog2(NUM_SM)` bits): Identifies originating SM for L2 crossbar return routing.
- `warp_id` / `req_id`: Caller transaction tag so out-of-order responses from non-blocking L1/MSHRs can be matched back to the requesting warp/lane.
- `is_write`: `1'b0` = Read, `1'b1` = Write.
- `addr` (32-bit): Physical byte address (or line-aligned address for fills).
- `wdata` (32-bit or 512-bit line) and `wstrb` (4-bit or 64-bit byte mask).

---

## 5. Step-by-Step Build Milestones

1. **Milestone 1 (`rtl/cache_pkg.sv`)**:
   Define all constants, address slicing helper functions (`get_l1_tag`, `get_l1_idx`, `get_l2_bank`, `get_l2_idx`, `get_l2_tag`, `get_line_addr`), enums (`req_op_t`), and packed structs (`l1_req_t`, `l1_resp_t`, `l2_req_t`, `l2_resp_t`, `dram_req_t`, `dram_resp_t`).
2. **Milestone 2 (`rtl/dram_model.sv`)**:
   Behavioral 512-bit line-granular DRAM with configurable latency pipeline and ready/valid interface + self-checking testbench.
3. **Milestone 3 (`rtl/l1_mshr.sv`)**:
   CAM-searchable primary MSHR table (`L1_MSHR_ENTRIES = 8`) + secondary sub-request queue (`L1_MSHR_SUBREQ = 4`). Supports:
   - Hit/miss lookup against `line_addr`
   - Primary entry allocation when no entry matches
   - Secondary request merge when `line_addr` already has an outstanding MSHR entry
   - Stall (`mshr_full`) when all primary entries are busy or target entry's sub-request queue is full
   - Line fill completion & sequential draining of all waiting sub-requests
4. **Milestone 4 (`rtl/l1_cache.sv`)**:
   4-way set-associative tag/data arrays + PLRU + FSM/pipeline integrating the MSHR so hits proceed while misses are in flight (**hit-under-miss**).
5. **Milestone 5 (`rtl/warp_coalescer.sv`)**:
   Accepts `WARP_LANES` parallel per-thread requests, groups lanes sharing the same `line_addr`, combines byte enables/data, and streams coalesced requests to L1 while returning per-lane responses.
6. **Milestone 6 (`rtl/l2_crossbar.sv`, `rtl/l2_bank.sv`)**:
   Round-robin arbitrated crossbar from `NUM_SM` L1s to `NUM_L2_BANKS` L2 banks + banked write-back L2 cache with MSHR & eviction buffer.
7. **Milestone 7 (`rtl/gpu_cache_top.sv`)**:
   Full integration, performance counter module, and comprehensive multi-SM GPU workload testbench (coalesced stride-1 loads, strided divergent loads, hit-under-miss bursts, MSHR saturation, bank conflicts).
