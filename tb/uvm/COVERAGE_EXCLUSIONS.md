# UVM coverage model and exclusions

Coverage is functional (covergroups in `fabric_coverage`, sampled from
monitor events and per-cycle interface state), reported per run in the
log (`COV ...`) and via Verilator `--coverage-user` (`coverage.dat`,
annotated by the runner). Bin-hit counters are printed alongside the
covergroup percentages so a percentage can always be traced to counts.
Percentages are per-run; the regression as a whole (directed +
outstanding + contention + random seeds) is the coverage claim, not any
single test.

## Covergroups

`cg_txn` — sampled on each admitted AW/AR:
- `cp_mgr` {0,1,2}, `cp_dir` {WR,RD}, `cp_target` {S0,S1,S2,S3}
- `cp_len` beats {1, 2–4, 5–8, 9–16}
- `cp_out` outstanding-after-admission per manager/direction {1,2,3,4}
- `cp_qos` {0, 1–15} (carried through Arch-A; QoS scheduling is Arch-B)
- crosses `dir × target` (8), `mgr × target` (12)

`cg_resp` — sampled on B / final R beat:
- `cp_resp` {OKAY, DECERR}, `cp_dir`, cross `dir × resp` (4)

`cg_cycle` — sampled every cycle out of reset:
- `cp_aw_contend` / `cp_ar_contend`: managers asserting AWVALID/ARVALID
  {0,1,2,3}
- `cp_stall`: any channel stalled (VALID && !READY) vs none; per-channel
  stall-cycle counters (AW/AR/W/B/R/target-AW/target-AR/target-W) are
  printed separately.

## Exclusions and limitations (deliberate, with reasons)

1. **Illegal/unsupported requests are not driven.** FIXED/WRAP bursts,
   narrow/unaligned transfers, `AxSIZE != 3`, `AxLEN > 15`, 4-KiB
   crossing, exclusive/locked accesses, ATOPs, ACE/CHI, W interleaving —
   all outside the frozen subset (R-005/R-006); legality rejection is
   covered by directed/formal checks of `axi_request_legal`, not here.
   Consequently there is no coverage bin for illegal-request handling.
2. **SLVERR is never generated.** External responders always return OKAY;
   S3 returns DECERR. `cg_resp` therefore has no SLVERR bin. Response
   *propagation* of SLVERR remains covered by the cocotb oracle/formal
   router checks, not by this environment.
3. **Target queue depth 1.** Each behavioural target accepts one write
   and one read burst at a time (cocotb endpoint model: depth 8). This
   still creates target-slot backpressure and RR contention, but does not
   exercise deep target-side queueing or out-of-order target responses
   across IDs at one target.
4. **No same-address random races.** Random address slots are disjoint
   per manager (reuse distance ≥ 4 on S2, ≥ 16 elsewhere) so the
   scoreboard's RDATA snapshot at AR admission is well-defined.
   Read-after-write is checked in the drained directed phase; concurrent
   same-address W/R ordering is left to the cocotb oracle regressions.
5. **Reset is only initial.** No mid-traffic reset/abandonment test
   (R-009 epoch behaviour is covered by cocotb/formal); SVA does check
   no response/target VALID during the initial reset.
6. **Arbitration fairness is observed, not proven.** Contention coverage
   shows multi-manager AW/AR pressure and stall cycles; RR grant order/
   fairness bounds remain with the directed fairness checks and formal
   arbiter properties. No grant-order covergroup is claimed.
7. **Outstanding depth** bins {1..4} are per manager/direction as seen at
   admission; whether bin 4 is hit depends on the test (outstanding test
   targets it for reads). Write outstanding is limited by the single
   W-owner rule plus B backpressure, so WR bin 4 may legitimately miss —
   check the printed `outstanding_max[WR=.. RD=..]` per run rather than
   assuming closure.
8. **Attributes** CACHE/PROT/REGION are driven 0 and QoS is randomised
   but only binned zero/non-zero; attribute pass-through payload checking
   beyond addr/len/ID (cache/prot/region/qos at target) is not in the
   scoreboard. Arch-B QoS/aging scheduling is out of scope (Arch-A only).
9. **No timing/performance coverage.** Latency/throughput/fairness
   metrics belong to the benchmark flow; this environment is functional.
10. **Single clock, no CDC** (R-009/R-015), matching the DUT contract.
