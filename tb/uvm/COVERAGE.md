# Coverage closure

Measured 22 Dec 2026 (Verilator 5.055 devel, Accellera UVM
1800.2-2020.3.1, `run_uvm.sh`). Bins and exclusions are defined in
`COVERAGE_EXCLUSIONS.md`; this note records how they closed.

| Test | Txns | cg_txn | cg_resp | cg_cycle |
|---|---:|---:|---:|---:|
| directed | 30 | 100% | 100% | 100% |
| outstanding | 24 | 90.62% | 100% | 100% |
| contention | 72 | 62.50% | 66.67% | 100% |
| random seed 1 | 108 | 100% | 100% | 100% |
| random seed 2 | 108 | 100% | 100% | 100% |

Closure rationale:

- The claim is the regression, not each test. Directed and both random
  seeds hit every planned bin in all three covergroups on their own, so
  no bin depends on merging runs. Extra random seeds (3/4/5/42/99,
  144 txns each) also reached 100/100/100%.
- The lower numbers are by construction, not holes: outstanding drives
  only 16-beat bursts (length bins 1/2–4/5–8 empty), and contention
  sends everything to S0 with OKAY responses only (other targets and
  DECERR empty). Those bins are closed by directed/random.
- Outstanding depth: `cp_out` bins {1,2,3,4} are not crossed with
  direction. Bin 4 is hit by reads (`outstanding_max RD=4`); writes
  peaked at 3 (single W-owner rule + B backpressure), so write-depth-4
  is not claimed.
- Random stimulus on this Verilator build runs through the seeded
  xorshift fallback, not the constraint solver (`randomize()` returns
  0; see `README.md`). Coverage was still measured on the traffic
  actually driven, and a same-seed replay matched exactly.
- Everything in `COVERAGE_EXCLUSIONS.md` stays excluded: illegal
  requests, SLVERR, deep target queueing, same-address random races,
  mid-traffic reset, grant-order/fairness, attribute payloads, timing.
  Those are covered elsewhere (cocotb oracle, formal) or out of scope,
  and no coverage is claimed for them here.
