#!/usr/bin/env bash
set -euo pipefail

NUM_CLIENTS="${1:-12}"
MAX_CLIENTS="${2:-3}"
NUM_SERVERS="${3:-4}"

if (( NUM_CLIENTS < 1 || MAX_CLIENTS < 1 || NUM_SERVERS < 1 )); then
  echo "Usage: $0 [num_clients=12] [max_clients=3] [num_servers=4]" >&2
  exit 1
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$repo_root"

make >/dev/null

tmpdir=$(mktemp -d /tmp/cistSXXXXXX)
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
fi

reg_fifo="$tmpdir/reg.fifo"
srv_log="$tmpdir/server.log"

rm -rf /tmp/CloudIST
# Give generous per-server resources so reservations don't block on capacity
./cloudIst/cloudIST "$NUM_SERVERS" 64 128 32 4 "$MAX_CLIENTS" "$reg_fifo" >"$srv_log" 2>&1 &
server_pid=$!

for _ in $(seq 1 50); do
  [[ -p "$reg_fifo" ]] && break
  sleep 0.05
done
if [[ ! -p "$reg_fifo" ]]; then
  echo "FAIL: server FIFO not created" >&2
  cat "$srv_log" >&2 || true
  exit 1
fi

echo "Launching $NUM_CLIENTS concurrent clients (max_clients=$MAX_CLIENTS, servers=$NUM_SERVERS)..."
t_start=$(date +%s%3N)

pids=()
for i in $(seq 1 "$NUM_CLIENTS"); do
  srv_id=$(( ((i - 1) % NUM_SERVERS) + 1 ))
  conf="$tmpdir/c_${i}.conf"
  cat >"$conf" <<EOF
D VT_S_${i} tests/fixtures/input tests/fixtures/worker_fast.sh 1 1 1
R RES_S_${i} 60 VT_S_${i} 1 ${srv_id}
A RES_S_${i}
E 200
L
EOF
  timeout 60 ./client/client "$i" "$tmpdir/r_${i}.req" "$tmpdir/r_${i}.resp" "$reg_fifo" "$conf" \
    >"$tmpdir/c_${i}.out" 2>"$tmpdir/c_${i}.err" &
  pids+=("$!")
done

failures=0
for idx in "${!pids[@]}"; do
  cid=$((idx + 1))
  if ! wait "${pids[$idx]}"; then
    echo "FAIL: client $cid exited with error" >&2
    cat "$tmpdir/c_${cid}.err" >&2 || true
    failures=$((failures + 1))
    continue
  fi
  out="$tmpdir/c_${cid}.out"
  if ! grep -q "CloudIST - Connected!" "$out" ||
     ! grep -q "Defined VM VT_S_${cid}" "$out" ||
     ! grep -q "Reserved RES_S_${cid}" "$out" ||
     ! grep -q "Running reservation RES_S_${cid}" "$out" ||
     ! grep -q "show list" "$out"; then
    echo "FAIL: client $cid missing expected output" >&2
    cat "$out" "$tmpdir/c_${cid}.err" >&2 || true
    failures=$((failures + 1))
  fi
done

t_end=$(date +%s%3N)
echo "All $NUM_CLIENTS clients finished in $((t_end - t_start))ms (failures=$failures)"

# Wait for all 1s worker VMs to finish, then verify server is alive and clean
sleep 1.5
printf "L\nQ\n" | timeout 10 ./client/client 9999 "$tmpdir/chk.req" "$tmpdir/chk.resp" "$reg_fifo" \
  >"$tmpdir/chk.out" 2>"$tmpdir/chk.err"
if grep -q "VM ID :" "$tmpdir/chk.out"; then
  echo "FAIL: leftover VMs still hosted after all workers should have exited" >&2
  cat "$tmpdir/chk.out" >&2
  failures=$((failures + 1))
fi

if ! kill -0 "$server_pid" 2>/dev/null; then
  echo "FAIL: server died during stress test" >&2
  cat "$srv_log" >&2
  exit 1
fi

if (( failures != 0 )); then
  echo "STRESS TEST FAILED ($failures failures)" >&2
  cat "$srv_log" >&2
  exit 1
fi

echo "STRESS TEST PASSED: $NUM_CLIENTS clients served cleanly with max_clients=$MAX_CLIENTS!"
