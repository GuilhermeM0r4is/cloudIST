#!/usr/bin/env bash
set -euo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)

cd "$repo_root"

if ! make >/dev/null; then
  echo "FAIL: make failed" >&2
  exit 1
fi

tmpdir=$(mktemp -d /tmp/cistXXXXXX)
server_pid=""

cleanup() {
  if [[ -n "${server_pid:-}" ]] && kill -0 "$server_pid" 2>/dev/null; then
    kill -TERM "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$tmpdir"
  rm -rf /tmp/CloudIST
}
trap cleanup EXIT

# If cpulimit is not installed on this machine, provide a lightweight PATH shim
# so cloudIST's execlp("cpulimit", ...) still executes the worker script.
if ! command -v cpulimit >/dev/null 2>&1; then
  mkdir -p "$tmpdir/bin"
  cat >"$tmpdir/bin/cpulimit" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
  if [ "$1" = "--" ]; then
    shift
    break
  fi
  shift
done
exec "$@"
EOF
  chmod +x "$tmpdir/bin/cpulimit"
  export PATH="$tmpdir/bin:$PATH"
  echo "[NOTE] cpulimit not found; using PATH shim in $tmpdir/bin/cpulimit"
fi

start_cloudist() {
  local servers="$1" ram="$2" disk="$3" cpu="$4" max_clients="$5" reg_fifo="$6" log_file="$7"
  rm -rf /tmp/CloudIST
  ./cloudIst/cloudIST "$servers" "$ram" "$disk" "$cpu" 2 "$max_clients" "$reg_fifo" >"$log_file" 2>&1 &
  server_pid=$!
  for _ in $(seq 1 50); do
    if [[ -p "$reg_fifo" ]]; then
      return 0
    fi
    sleep 0.05
  done
  echo "FAIL: server did not create register FIFO $reg_fifo" >&2
  cat "$log_file" >&2 || true
  return 1
}

stop_cloudist() {
  if [[ -n "${server_pid:-}" ]] && kill -0 "$server_pid" 2>/dev/null; then
    kill -TERM "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  server_pid=""
}

run_client_timeout() {
  local secs="$1"
  shift
  timeout "$secs" ./client/client "$@"
}

# ==============================================================================
# TEST 1: Single client full lifecycle (D, R, L[RESERVED], A, L[RUNNING], L[empty])
# ==============================================================================
echo "=== Test 1: Full single-client lifecycle ==="
reg="$tmpdir/reg1.fifo"
srv_log="$tmpdir/srv1.log"
cli_out="$tmpdir/cli1.out"
cli_err="$tmpdir/cli1.err"

start_cloudist 2 4 8 2 2 "$reg" "$srv_log"
run_client_timeout 10 1 "$tmpdir/c1.req" "$tmpdir/c1.resp" "$reg" tests/confs/01_lifecycle.conf >"$cli_out" 2>"$cli_err"

grep -q "CloudIST - Connected!" "$cli_out" || { echo "FAIL T1: missing connect banner"; exit 1; }
grep -q "Defined VM VT_LIFE" "$cli_out" || { echo "FAIL T1: missing define"; exit 1; }
grep -q "Reserved RES_LIFE" "$cli_out" || { echo "FAIL T1: missing reserve"; exit 1; }
grep -q "VM ID : RES_LIFE_1 | VM Type: VT_LIFE | Server ID: 1 | State: RESERVED" "$cli_out" || { echo "FAIL T1: missing RESERVED in L"; cat "$cli_out"; exit 1; }
grep -q "VM ID : RES_LIFE_1 | VM Type: VT_LIFE | Server ID: 1 | State: RUNNING" "$cli_out" || { echo "FAIL T1: missing RUNNING in L"; cat "$cli_out"; exit 1; }
[[ ! -e "$tmpdir/c1.req" && ! -e "$tmpdir/c1.resp" ]] || { echo "FAIL T1: client FIFOs not unlinked"; exit 1; }
stop_cloudist
echo "PASS: Test 1"

# ==============================================================================
# TEST 2: Shared VMTypes across clients + max 1 reservation per session
# ==============================================================================
echo "=== Test 2: Shared VMTypes & 1-reservation-per-session ==="
reg="$tmpdir/reg2.fifo"
start_cloudist 2 4 8 2 2 "$reg" "$tmpdir/srv2.log"

run_client_timeout 10 10 "$tmpdir/c10.req" "$tmpdir/c10.resp" "$reg" tests/confs/02_shared_definer.conf >"$tmpdir/c10.out" 2>"$tmpdir/c10.err"
run_client_timeout 10 11 "$tmpdir/c11.req" "$tmpdir/c11.resp" "$reg" tests/confs/02_shared_user.conf >"$tmpdir/c11.out" 2>"$tmpdir/c11.err"

grep -q "Reserved RES_SH2" "$tmpdir/c11.out" || { echo "FAIL T2: client 2 could not use shared VMType"; cat "$tmpdir/c11.out" "$tmpdir/c11.err"; exit 1; }
grep -q "Error making reservation RES_SH2_DUP" "$tmpdir/c11.err" || { echo "FAIL T2: 2nd reservation in same session did not fail"; cat "$tmpdir/c11.err"; exit 1; }
grep -q "VM ID : RES_SH2_1 | VM Type: VT_SHARED | Server ID: 2 | State: RUNNING" "$tmpdir/c11.out" || { echo "FAIL T2: missing RUNNING VM"; exit 1; }
stop_cloudist
echo "PASS: Test 2"

# ==============================================================================
# TEST 3: max_clients=2 concurrency & blocking of 3rd client
# ==============================================================================
echo "=== Test 3: Concurrency & max_clients=2 blocking ==="
reg="$tmpdir/reg3.fifo"
start_cloudist 2 8 16 4 2 "$reg" "$tmpdir/srv3.log"

for idx in 1 2 3; do
  cat >"$tmpdir/hold_$idx.conf" <<EOF
D VT_H_$idx tests/fixtures/input tests/fixtures/worker_fast.sh 1 1 1
R RES_H_$idx 60 VT_H_$idx 1 1
E 1500
EOF
done

t0=$(date +%s%3N)
run_client_timeout 15 21 "$tmpdir/h1.req" "$tmpdir/h1.resp" "$reg" "$tmpdir/hold_1.conf" >"$tmpdir/h1.out" 2>"$tmpdir/h1.err" &
p1=$!
run_client_timeout 15 22 "$tmpdir/h2.req" "$tmpdir/h2.resp" "$reg" "$tmpdir/hold_2.conf" >"$tmpdir/h2.out" 2>"$tmpdir/h2.err" &
p2=$!
sleep 0.2
run_client_timeout 15 23 "$tmpdir/h3.req" "$tmpdir/h3.resp" "$reg" "$tmpdir/hold_3.conf" >"$tmpdir/h3.out" 2>"$tmpdir/h3.err" &
p3=$!

wait "$p1" "$p2"
t12=$(date +%s%3N)
wait "$p3"
t3=$(date +%s%3N)

elapsed_12=$((t12 - t0))
elapsed_3=$((t3 - t0))
echo "  Clients 1&2 finished in ${elapsed_12}ms; Client 3 finished in ${elapsed_3}ms"

# Clients 1 & 2 run in parallel (~1500ms, definitely < 2600ms).
# Client 3 must wait for 1 or 2 (~1500ms) + run its own (~1500ms) => >= 2500ms.
if (( elapsed_12 >= 2600 )); then
  echo "FAIL T3: Clients 1 & 2 did not run concurrently (${elapsed_12}ms)" >&2
  exit 1
fi
if (( elapsed_3 < 2500 )); then
  echo "FAIL T3: Client 3 did not block for max_clients=2 (${elapsed_3}ms)" >&2
  exit 1
fi

for idx in 1 2 3; do
  grep -q "Reserved RES_H_$idx" "$tmpdir/h$idx.out" || { echo "FAIL T3: client $idx failed"; exit 1; }
done
stop_cloudist
echo "PASS: Test 3"

# ==============================================================================
# TEST 4: Abrupt death (SIGKILL) with PENDING vs RUNNING reservations + slot recovery
# ==============================================================================
echo "=== Test 4: kill -9 client cleanup (PENDING vs RUNNING) & slot recovery ==="
reg="$tmpdir/reg4.fifo"
start_cloudist 2 4 8 2 1 "$reg" "$tmpdir/srv4.log"

# 4a: kill -9 while PENDING (consumes all 4GB RAM on server 1)
stdbuf -oL ./client/client 31 "$tmpdir/k1.req" "$tmpdir/k1.resp" "$reg" tests/confs/03_pending_kill.conf >"$tmpdir/k1.out" 2>"$tmpdir/k1.err" &
kp1=$!
for _ in $(seq 1 40); do
  grep -q "Reserved RES_PEND" "$tmpdir/k1.out" 2>/dev/null && break
  sleep 0.05
done
kill -9 "$kp1"
wait "$kp1" 2>/dev/null || true
rm -f "$tmpdir/k1.req" "$tmpdir/k1.resp"

# Client 32 (max_clients=1!) must NOT hang on slot or on Server 1 RAM!
cat >"$tmpdir/after_pend.conf" <<'EOF'
L
R RES_AFTER 60 VT_HEAVY 1 1
A RES_AFTER
E 2200
L
EOF
run_client_timeout 10 32 "$tmpdir/k2.req" "$tmpdir/k2.resp" "$reg" "$tmpdir/after_pend.conf" >"$tmpdir/k2.out" 2>"$tmpdir/k2.err"
if grep -q "RES_PEND" "$tmpdir/k2.out"; then
  echo "FAIL T4a: PENDING reservation was not cleaned up after kill -9" >&2
  cat "$tmpdir/k2.out" >&2
  exit 1
fi
grep -q "Reserved RES_AFTER" "$tmpdir/k2.out" || { echo "FAIL T4a: resources from PENDING were not freed"; cat "$tmpdir/k2.out" "$tmpdir/k2.err"; exit 1; }

# 4b: kill -9 while RUNNING -> VM must KEEP running!
stdbuf -oL ./client/client 33 "$tmpdir/k3.req" "$tmpdir/k3.resp" "$reg" tests/confs/04_running_kill.conf >"$tmpdir/k3.out" 2>"$tmpdir/k3.err" &
kp3=$!
for _ in $(seq 1 40); do
  grep -q "Running reservation RES_RUN_KEEP" "$tmpdir/k3.out" 2>/dev/null && break
  sleep 0.05
done
kill -9 "$kp3"
wait "$kp3" 2>/dev/null || true
rm -f "$tmpdir/k3.req" "$tmpdir/k3.resp"

cat >"$tmpdir/check_run.conf" <<'EOF'
L
E 2500
L
EOF
run_client_timeout 10 34 "$tmpdir/k4.req" "$tmpdir/k4.resp" "$reg" "$tmpdir/check_run.conf" >"$tmpdir/k4.out" 2>"$tmpdir/k4.err"
grep -q "VM ID : RES_RUN_KEEP_1 | VM Type: VT_RUN | Server ID: 1 | State: RUNNING" "$tmpdir/k4.out" || {
  echo "FAIL T4b: RUNNING VM did not survive client kill -9" >&2
  cat "$tmpdir/k4.out" "$tmpdir/k4.err" >&2
  exit 1
}

stop_cloudist
echo "PASS: Test 4"

# ==============================================================================
# TEST 5: Interactive stdin + Q disconnect
# ==============================================================================
echo "=== Test 5: Interactive stdin & Q disconnect ==="
reg="$tmpdir/reg5.fifo"
start_cloudist 1 4 8 2 2 "$reg" "$tmpdir/srv5.log"
printf "D VT_Q tests/fixtures/input tests/fixtures/worker_fast.sh 1 1 1\nR RES_Q 60 VT_Q 1 1\nL\nQ\n" | \
  run_client_timeout 10 41 "$tmpdir/q1.req" "$tmpdir/q1.resp" "$reg" >"$tmpdir/q1.out" 2>"$tmpdir/q1.err"
grep -q "VM ID : RES_Q_1 | VM Type: VT_Q | Server ID: 1 | State: RESERVED" "$tmpdir/q1.out" || {
  echo "FAIL T5: Q interactive session failed" >&2
  cat "$tmpdir/q1.out" "$tmpdir/q1.err" >&2
  exit 1
}
# Check PENDING cleanup after clean Q disconnect too
printf "L\nQ\n" | run_client_timeout 10 42 "$tmpdir/q2.req" "$tmpdir/q2.resp" "$reg" >"$tmpdir/q2.out" 2>"$tmpdir/q2.err"
if grep -q "RES_Q_1" "$tmpdir/q2.out"; then
  echo "FAIL T5: PENDING reservation survived clean Q disconnect" >&2
  cat "$tmpdir/q2.out" >&2
  exit 1
fi
stop_cloudist
echo "PASS: Test 5"

# ==============================================================================
# TEST 6: Multi-VM reservation (3 VMs) + concurrent LIST
# ==============================================================================
echo "=== Test 6: Multi-VM reservation & concurrent LIST ==="
reg="$tmpdir/reg6.fifo"
start_cloudist 2 8 16 4 4 "$reg" "$tmpdir/srv6.log"

cat >"$tmpdir/m1.conf" <<'EOF'
D VT_M1 tests/fixtures/input tests/fixtures/worker_fast.sh 1 1 1
R RES_M1 60 VT_M1 3 1
A RES_M1
E 300
L
E 1200
L
EOF
cat >"$tmpdir/m2.conf" <<'EOF'
D VT_M2 tests/fixtures/input tests/fixtures/worker_fast.sh 1 1 1
R RES_M2 60 VT_M2 2 2
A RES_M2
E 300
L
E 1200
L
EOF

run_client_timeout 15 51 "$tmpdir/m1.req" "$tmpdir/m1.resp" "$reg" "$tmpdir/m1.conf" >"$tmpdir/m1.out" 2>"$tmpdir/m1.err" &
mp1=$!
run_client_timeout 15 52 "$tmpdir/m2.req" "$tmpdir/m2.resp" "$reg" "$tmpdir/m2.conf" >"$tmpdir/m2.out" 2>"$tmpdir/m2.err" &
mp2=$!
wait "$mp1" "$mp2"

for vm_idx in 1 2 3; do
  grep -q "VM ID : RES_M1_${vm_idx} | VM Type: VT_M1 | Server ID: 1 | State: RUNNING" "$tmpdir/m1.out" || {
    echo "FAIL T6: missing RES_M1_${vm_idx} in m1 listing" >&2
    cat "$tmpdir/m1.out" "$tmpdir/m1.err" >&2
    exit 1
  }
done

# After 1.5s all 5 VMs across both clients must be gone
printf "L\nQ\n" | run_client_timeout 10 53 "$tmpdir/m3.req" "$tmpdir/m3.resp" "$reg" >"$tmpdir/m3.out" 2>"$tmpdir/m3.err"
if grep -q "VM ID :" "$tmpdir/m3.out"; then
  echo "FAIL T6: VMs still present after completion" >&2
  cat "$tmpdir/m3.out" >&2
  exit 1
fi

stop_cloudist
echo "PASS: Test 6"

echo "ALL FUNCTIONAL & CONCURRENCY TESTS PASSED!"
