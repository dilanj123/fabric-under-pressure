# Fabric Arch-A UVM environment

SystemVerilog UVM (Accellera 1800.2-2020.3.1) environment for
`axi_fabric_a` — Architecture A, per-target round-robin, 3 managers /
4 logical targets (S0/S1/S2 external, S3 internal DECERR). It complements,
and does not replace, the cocotb/Python-oracle regressions and formal
checks: same documented AXI4 subset (64-bit data, 32-bit address, 4-bit
manager IDs widened to 6-bit internal IDs, aligned INCR bursts of
1–16 beats, no 4-KiB crossing; `docs/REQUIREMENTS.md` R-003..R-007).

## Layout

| File | Contents |
|---|---|
| `fabric_if.sv` | Manager/target interface + SVA VALID/payload-stability and reset assertions on every channel |
| `fabric_uvm_pkg.sv` | Transaction (`fabric_item`, constrained-random), sequences (random / directed / contention / outstanding + virtual sequence), driver, per-manager monitor, target monitor, agent, scoreboard, coverage, env, tests |
| `fabric_target_responder.sv` | Behavioural S0/S1/S2 target: byte memory, WSTRB, seeded-LFSR READY/VALID stalls |
| `fabric_uvm_top.sv` | DUT + responders + reset + `run_test()` |
| `run_uvm.sh` | Build once, run the regression (below) |
| `COVERAGE_EXCLUSIONS.md` | Coverage model, bins, and what is deliberately not covered |
| `COVERAGE.md` | Measured coverage closure and rationale |

## Design points

- **All three managers concurrently**, one agent (sequencer/driver/monitor)
  each. Per-direction channel engines do not wait for B/R, so reads/writes can be outstanding
  (fabric limit 4/direction/manager); each engine serialises its own
  channel (single W owner per manager). BREADY/
  RREADY toggle from a seeded LFSR (~75% ready) for response backpressure.
- **Independent scoreboard expectation.** From manager-side handshakes
  only, the scoreboard decodes the target itself, snapshots expected
  RDATA from its own byte-memory model, and checks: target AW/AR routing,
  internal ID `{manager,id}`, address/length payload, target W data/
  strobe/last delivery, BRESP/RRESP (OKAY vs S3 DECERR), RDATA, RLAST/
  WLAST beat counts, duplicate live IDs, premature/extra responses, and
  full drain at end of test. It never reads DUT internals.
- **Random stimulus, honestly:** the item carries class constraints with
  `dist` (target/length/direction/strobe) and the sequence calls
  `item.randomize()`, but on this Verilator 5.055 build `randomize()`
  returns 0 for this constraint set (inline `with {}` dist also failed;
  the earlier smoke's unconstrained `rand bit[7:0]` worked). The sequence
  therefore logs `SEQ_FALLBACK` and assigns fields from a seeded
  xorshift32 with the same distributions — that fallback is what
  actually runs here, and the constraints remain for simulators with a
  full solver. Each item is `srandom()`-seeded from `+SEED`;
  driver/target stalls are seeded LFSRs, so a seed replays exactly
  (the runner diffs a same-seed rerun).
- **Negative defect test:** `+CORRUPT_EXPECT=1` flips the first expected
  BRESP in the scoreboard; the run must report `SB_MISMATCH` and
  `FABRIC_UVM_RESULT FAIL`. The runner treats "caught" as pass and
  "not caught" as regression failure.
- Address slots are disjoint per manager in random traffic so concurrent
  transactions do not race on one address; read-after-write data checking
  is done in a drained directed phase. See `COVERAGE_EXCLUSIONS.md`.

## Tests (`+UVM_TESTNAME=...`)

| Test | Stimulus |
|---|---|
| `fabric_directed_test` | Per manager: W/R to each of S0–S3, lengths 1/2/4/8/16, then drained read-after-write on S0 (30 txns) |
| `fabric_outstanding_test` | Per manager: 4 concurrent 16-beat reads (one per target), then 4 writes (24 txns) |
| `fabric_contention_test` | All managers → S0, alternating W/R, lengths 1/2/4/8/16 (RR arbitration + backpressure) |
| `fabric_random_test` | Constrained-random, `+N` items/manager (default 36), `+SEED` |

Plusargs: `+SEED=<int>`, `+N=<int>`, `+CORRUPT_EXPECT=1`.

## Run

```sh
tb/uvm/run_uvm.sh            # LOGDIR/SEED/N/UVM_HOME/VERILATOR overridable
```

Defaults: `UVM_HOME=~/workspace/tools/uvm/1800.2-2020.3.1/src`,
`VERILATOR=~/workspace/tools/oss-cad-suite/bin/verilator`,
`LOGDIR=tb/uvm/logs`. The runner builds once (`--binary --timing
--coverage-user`, `UVM_NO_DPI`), runs directed/outstanding/contention/
random×2 seeds/random replay/negative, diffs the replay summary, and
annotates `coverage.dat` with `verilator_coverage` when available.
Each run prints `FABRIC_UVM_RESULT PASS|FAIL ... completed/checks/
mismatches` plus scoreboard and coverage summaries; the script exits
non-zero unless every positive case passes, the negative case is caught,
and the replay matches.
