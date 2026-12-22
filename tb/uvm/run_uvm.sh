#!/usr/bin/env bash
# run_uvm.sh -- build once, run the Fabric Arch-A UVM regression.
#
# Env:
#   UVM_HOME   Accellera UVM src dir (default ~/workspace/tools/uvm/1800.2-2020.3.1/src)
#   VERILATOR  verilator binary       (default ~/workspace/tools/oss-cad-suite/bin/verilator)
#   LOGDIR     logs/build root        (default <repo>/tb/uvm/logs)
#   SEED       base seed              (default 1)
#   N          random items/manager   (default 36)
#
# Runs: directed, outstanding, contention, random(SEED), random(SEED+1),
# random replay(SEED again, log diffed for determinism), and a negative
# CORRUPT_EXPECT run that must be caught by the scoreboard.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
UVM_HOME="${UVM_HOME:-$HOME/workspace/tools/uvm/1800.2-2020.3.1/src}"
VERILATOR="${VERILATOR:-$HOME/workspace/tools/oss-cad-suite/bin/verilator}"
LOGDIR="${LOGDIR:-$ROOT/tb/uvm/logs}"
SEED="${SEED:-1}"
N="${N:-36}"
mkdir -p "$LOGDIR/build"

RTL=(
  rtl/fabric_addr_map_pkg.sv rtl/axi_address_decoder.sv rtl/axi_request_legal.sv
  rtl/axi_outstanding_tracker.sv rtl/axi_write_owner.sv rtl/axi_write_state_bank.sv
  rtl/axi_read_state_bank.sv rtl/axi_rr_arbiter_3.sv rtl/axi_rr_arbiter_4.sv
  rtl/axi_aw_target_scheduler_a.sv rtl/axi_aw_target_path_a.sv
  rtl/axi_ar_target_scheduler_a.sv rtl/axi_ar_target_path_a.sv rtl/axi_w_target_path.sv
  rtl/axi_b_response_router.sv rtl/axi_r_response_router.sv rtl/axi_s3_error_target.sv
  rtl/axi_fabric_a.sv
)
TB=(tb/uvm/fabric_if.sv tb/uvm/fabric_target_responder.sv
    tb/uvm/fabric_uvm_pkg.sv tb/uvm/fabric_uvm_top.sv)

echo "== verilator: $("$VERILATOR" --version)"
echo "== UVM_HOME:  $UVM_HOME"
"$VERILATOR" --binary --timing --coverage-user -j "${JOBS:-2}" \
  --top-module fabric_uvm_top \
  -I"$UVM_HOME" +define+UVM_NO_DPI \
  -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --Mdir "$LOGDIR/build/obj" -o "$LOGDIR/build/fabric_uvm" \
  "$UVM_HOME/uvm.sv" "${RTL[@]}" "${TB[@]}" \
  >"$LOGDIR/build.log" 2>&1
rc=$?
if [ $rc -ne 0 ]; then echo "BUILD FAIL rc=$rc (see $LOGDIR/build.log)"; tail -n 40 "$LOGDIR/build.log"; exit $rc; fi
echo "== build OK"

fail=0
run_case() {  # name test seed extra_plusargs expect(PASS|FAIL_CAUGHT)
  local name="$1" test="$2" seed="$3" extra="$4" expect="$5"
  local log="$LOGDIR/$name.log"
  ( cd "$LOGDIR" && "$LOGDIR/build/fabric_uvm" \
      "+UVM_TESTNAME=$test" "+SEED=$seed" "+N=$N" $extra ) >"$log" 2>&1
  local rc=$?
  local verdict
  verdict="$(grep -o 'FABRIC_UVM_RESULT [A-Z]*' "$log" | tail -n1)"
  echo "[$name] rc=$rc $verdict $(grep -o 'completed=[0-9]* checks=[0-9]* mismatches=[0-9]*' "$log" | tail -n1)"
  grep -E 'COV.*cg_txn|SB .*admitted' "$log" | sed 's/^/    /'
  if [ "$expect" = PASS ]; then
    if [ "$verdict" != "FABRIC_UVM_RESULT PASS" ]; then echo "    UNEXPECTED (wanted PASS)"; fail=1; fi
  else
    if [ "$verdict" = "FABRIC_UVM_RESULT FAIL" ] && grep -q 'SB_MISMATCH' "$log"; then
      echo "    negative defect correctly caught by scoreboard"
    else
      echo "    NEGATIVE TEST NOT CAUGHT"; fail=1
    fi
  fi
}

run_case directed    fabric_directed_test    "$SEED"       "" PASS
run_case outstanding fabric_outstanding_test "$SEED"       "" PASS
run_case contention  fabric_contention_test  "$SEED"       "" PASS
run_case random_s"$SEED"     fabric_random_test "$SEED"    "" PASS
run_case random_s$((SEED+1)) fabric_random_test $((SEED+1)) "" PASS
run_case random_replay fabric_random_test  "$SEED"       "" PASS
run_case negative_corrupt fabric_random_test "$SEED" "+CORRUPT_EXPECT=1" FAIL_CAUGHT

# Seed replay determinism: same seed -> identical verdict/coverage lines.
for f in random_s"$SEED" random_replay; do
  grep -E 'FABRIC_UVM_RESULT|COV|SB .*admitted' "$LOGDIR/$f.log" >"$LOGDIR/$f.summary"
done
if diff -q "$LOGDIR/random_s$SEED.summary" "$LOGDIR/random_replay.summary" >/dev/null; then
  echo "[replay] seed $SEED summary identical across runs"
else
  echo "[replay] MISMATCH between same-seed runs"; fail=1
fi

# User-coverage annotation if the tool is present.
VC="$(dirname "$VERILATOR")/verilator_coverage"
if [ -x "$VC" ] && [ -f "$LOGDIR/coverage.dat" ]; then
  "$VC" --annotate "$LOGDIR/coverage_annotated" "$LOGDIR/coverage.dat" \
    >"$LOGDIR/coverage_annotate.log" 2>&1 || true
  echo "[coverage] verilator_coverage annotate -> $LOGDIR/coverage_annotated (see log)"
fi

if [ $fail -eq 0 ]; then echo "UVM REGRESSION PASS"; else echo "UVM REGRESSION FAIL"; fi
exit $fail
