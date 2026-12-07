#!/usr/bin/env bash
# ==============================================================================
# Suite Unificada de Testes — CloudIST Parte 2 (Guião Oficial + 70+ Stress/Edge)
# Baseada em: https://github.com/tecnico-so/test-guide_cloudist_part-2
#
# Utilização:
#   ./tests/suite_50.sh                 # Todos os 66 testes do Exercício 1 (T01..T50, T57..T72)
#   ./tests/suite_50.sh --ex2           # Todos os 76 testes (Exercício 1 + Exercício 2)
#   ./tests/suite_50.sh --guide         # Apenas os testes do Guião Oficial (T19,T20,T21,T39 [+T51..T56 com --ex2])
#   ./tests/suite_50.sh --exact-wait    # Usa E 15000 (15s) no T39, tal como no guião oficial
#   ./tests/suite_50.sh --only T40      # Corre apenas um teste específico (ex.: T40)
#   ./tests/suite_50.sh --fail-fast     # Pára imediatamente na primeira falha
#   ./tests/suite_50.sh --no-color      # Desativa cores ANSI
# ==============================================================================
set -uo pipefail

RUN_EX2=0
GUIDE_ONLY=0
GUIDE_WAIT_MS=1200
ONLY_TEST=""
FAIL_FAST=0
USE_COLOR=auto

while (( $# > 0 )); do
  case "$1" in
    --ex2)
      RUN_EX2=1
      shift
      ;;
    --guide)
      GUIDE_ONLY=1
      shift
      ;;
    --exact-wait)
      GUIDE_WAIT_MS=15000
      shift
      ;;
    --only)
      ONLY_TEST="${2:-}"
      shift 2
      ;;
    --fail-fast)
      FAIL_FAST=1
      shift
      ;;
    --no-color)
      USE_COLOR=never
      shift
      ;;
    --color)
      USE_COLOR=always
      shift
      ;;
    -h|--help)
      sed -n '2,13p' "$0"
      exit 0
      ;;
    *)
      echo "Argumento desconhecido: $1 (use --help)" >&2
      exit 1
      ;;
  esac
done

# Configurar cores ANSI (respeita TTY e NO_COLOR)
if [[ "$USE_COLOR" == "always" ]] || { [[ "$USE_COLOR" == "auto" && -t 1 && -z "${NO_COLOR:-}" ]]; }; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_RED=$'\033[31m'
  C_GREEN=$'\033[32m'
  C_YELLOW=$'\033[33m'
  C_CYAN=$'\033[36m'
  C_BRED=$'\033[1;31m'
  C_BGREEN=$'\033[1;32m'
  C_BYELLOW=$'\033[1;33m'
  C_BCYAN=$'\033[1;36m'
  C_BWHITE=$'\033[1;37m'
else
  C_RESET="" C_BOLD="" C_DIM="" C_RED="" C_GREEN="" C_YELLOW="" C_CYAN=""
  C_BRED="" C_BGREEN="" C_BYELLOW="" C_BCYAN="" C_BWHITE=""
fi

print_group() {
  if [[ -n "$ONLY_TEST" || "$GUIDE_ONLY" == "1" ]]; then
    return 0
  fi
  printf "\n%s▸ %s%s\n" "$C_BCYAN" "$1" "$C_RESET"
  printf "%s──────────────────────────────────────────────────────────────────────────%s\n" "$C_DIM" "$C_RESET"
}

script_dir=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
cd "$repo_root"

if ! make >/dev/null; then
  echo "FATAL: make falhou" >&2
  exit 1
fi

tmpdir=$(mktemp -d /tmp/c50_XXXX)
mkdir -p "$tmpdir/entradas" "$tmpdir/nested/a/b"
echo "orig-data" >"$tmpdir/nested/a/b/data.txt"
touch "$tmpdir/regular_file.txt"

cat >"$tmpdir/vm_fast.sh" <<'EOF'
#!/bin/sh
sleep 0.25
EOF
cat >"$tmpdir/vm_med.sh" <<'EOF'
#!/bin/sh
sleep 0.7
EOF
cat >"$tmpdir/vm_slow.sh" <<'EOF'
#!/bin/sh
sleep 1.6
EOF
cat >"$tmpdir/vm_fail42.sh" <<'EOF'
#!/bin/sh
exit 42
EOF
cat >"$tmpdir/vm_sleep15.sh" <<'EOF'
#!/bin/sh
sleep 15
EOF
cat >"$tmpdir/vm_stubborn.sh" <<'EOF'
#!/bin/sh
trap '' TERM
sleep 15
EOF
chmod +x "$tmpdir"/vm_*.sh

# Fallback shim para cpulimit caso não exista na máquina local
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
  printf "%s[NOTA]%s cpulimit não encontrado; a usar shim temporário\n" "$C_BYELLOW" "$C_RESET"
fi

TS=""
if (( RUN_EX2 == 1 )); then
  TS=" 60"
fi

server_pid=""
bg_pids=()
PASS_COUNT=0
FAIL_COUNT=0
FAILED_LIST=()

cleanup_all() {
  for p in "${bg_pids[@]:-}"; do
    if [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null; then
      kill -9 "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true
    fi
  done
  if [[ -n "${server_pid:-}" ]] && kill -0 "$server_pid" 2>/dev/null; then
    kill -TERM "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$tmpdir" /tmp/CloudIST
}
trap cleanup_all EXIT

now_ms() { date +%s%3N; }

start_server() {
  local s="$1" ram="$2" disk="$3" cpu="$4" cores="$5" mc="$6" reg="$7" log="$8"
  stop_server
  rm -rf /tmp/CloudIST
  rm -f "$reg"
  stdbuf -oL -eL ./cloudIst/cloudIST "$s" "$ram" "$disk" "$cpu" "$cores" "$mc" "$reg" >"$log" 2>&1 &
  server_pid=$!
  for _ in $(seq 1 60); do
    [[ -p "$reg" ]] && return 0
    sleep 0.05
  done
  return 1
}

stop_server() {
  if [[ -n "${server_pid:-}" ]] && kill -0 "$server_pid" 2>/dev/null; then
    kill -TERM "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  server_pid=""
}

kill_bg() {
  for p in "${bg_pids[@]:-}"; do
    if [[ -n "$p" ]] && kill -0 "$p" 2>/dev/null; then
      kill -9 "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true
    fi
  done
  bg_pids=()
}

wait_pattern() {
  local file="$1" pat="$2" tries="${3:-100}"
  for _ in $(seq 1 "$tries"); do
    grep -q "$pat" "$file" 2>/dev/null && return 0
    sleep 0.05
  done
  return 1
}

is_guide_test() {
  case "$1" in
    T19|T20|T21|T39|T51|T52|T53|T54|T55|T56) return 0 ;;
    *) return 1 ;;
  esac
}

run_test() {
  local tid="$1" desc="$2" fn="$3"
  if [[ -n "$ONLY_TEST" && "$ONLY_TEST" != "$tid" ]]; then
    return 0
  fi
  if (( GUIDE_ONLY == 1 )) && ! is_guide_test "$tid"; then
    return 0
  fi
  local t0 t1 dt
  t0=$(now_ms)
  if "$fn"; then
    t1=$(now_ms)
    dt=$((t1 - t0))
    PASS_COUNT=$((PASS_COUNT + 1))
    printf "  %s✓ PASS%s  %s%-4s%s %s(%4dms)%s  %s\n" \
      "$C_BGREEN" "$C_RESET" "$C_BOLD" "$tid" "$C_RESET" "$C_DIM" "$dt" "$C_RESET" "$desc"
  else
    t1=$(now_ms)
    dt=$((t1 - t0))
    FAIL_COUNT=$((FAIL_COUNT + 1))
    FAILED_LIST+=("$tid: $desc")
    printf "  %s✗ FAIL%s  %s%-4s%s %s(%4dms)%s  %s%s%s\n" \
      "$C_BRED" "$C_RESET" "$C_BOLD" "$tid" "$C_RESET" "$C_DIM" "$dt" "$C_RESET" "$C_RED" "$desc" "$C_RESET" >&2
    kill_bg
    stop_server
    if (( FAIL_FAST == 1 )); then
      exit 1
    fi
  fi
  kill_bg
  stop_server
}

# ==============================================================================
# GRUPO A — Argumentos e Limites de Arranque (T01..T08)
# ==============================================================================

t01_server_bad_argc() {
  ! ./cloudIst/cloudIST 1 4 10 4 4 >/dev/null 2>&1 &&
  ! ./cloudIst/cloudIST 1 4 10 4 4 2 "$tmpdir/r01" extra >/dev/null 2>&1
}

t02_server_bad_values() {
  ! ./cloudIst/cloudIST 0 4 10 4 4 2 "$tmpdir/r02a" >/dev/null 2>&1 &&
  ! ./cloudIst/cloudIST 1 4 10 4 0 2 "$tmpdir/r02b" >/dev/null 2>&1 &&
  ! ./cloudIst/cloudIST 1 4 10 4 4 0 "$tmpdir/r02c" >/dev/null 2>&1 &&
  ! ./cloudIst/cloudIST 1 4 10 0 4 2 "$tmpdir/r02d" >/dev/null 2>&1 &&
  ! ./cloudIst/cloudIST 1 0 10 4 4 2 "$tmpdir/r02e" >/dev/null 2>&1
}

t03_client_bad_argc() {
  ! ./client/client 1 "$tmpdir/p03" "$tmpdir/s03" >/dev/null 2>&1 &&
  ! ./client/client 1 "$tmpdir/p03" "$tmpdir/s03" "$tmpdir/r03" a.conf extra >/dev/null 2>&1
}

t04_client_bad_id() {
  ! ./client/client abc "$tmpdir/p04" "$tmpdir/s04" "$tmpdir/r04" >/dev/null 2>&1 &&
  ! ./client/client -5 "$tmpdir/p04" "$tmpdir/s04" "$tmpdir/r04" >/dev/null 2>&1
}

t05_client_bad_conf() {
  touch "$tmpdir/bad.txt"
  ! ./client/client 1 "$tmpdir/p05" "$tmpdir/s05" "$tmpdir/r05" "$tmpdir/bad.txt" >/dev/null 2>&1 &&
  ! ./client/client 1 "$tmpdir/p05" "$tmpdir/s05" "$tmpdir/r05" "$tmpdir/nao_existe.conf" >/dev/null 2>&1
}

t06_client_no_server_fifo() {
  local p="$tmpdir/p06" s="$tmpdir/s06"
  ! timeout 5 ./client/client 1 "$p" "$s" "$tmpdir/inexistente.fifo" </dev/null >/dev/null 2>&1 &&
  [[ ! -e "$p" && ! -e "$s" ]]
}

t07_client_fifo_path_39_chars() {
  local reg="$tmpdir/r07"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv07.log" || return 1
  local prefix="$tmpdir/"
  local pad_len=$(( 39 - ${#prefix} ))
  local p39="${prefix}$(printf 'p%.0s' $(seq 1 "$pad_len"))"
  local s39="${prefix}$(printf 's%.0s' $(seq 1 "$pad_len"))"
  (( ${#p39} == 39 && ${#s39} == 39 )) || return 1
  printf "Q\n" | timeout 10 ./client/client 7 "$p39" "$s39" "$reg" >"$tmpdir/c07.out" 2>"$tmpdir/c07.err" &&
  grep -q "CloudIST - Connected!" "$tmpdir/c07.out" &&
  [[ ! -e "$p39" && ! -e "$s39" ]]
}

t08_client_fifo_path_40_chars_rejected() {
  local reg="$tmpdir/r08"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv08.log" || return 1
  local prefix="$tmpdir/"
  local pad_len=$(( 40 - ${#prefix} ))
  local p40="${prefix}$(printf 'p%.0s' $(seq 1 "$pad_len"))"
  (( ${#p40} == 40 )) || return 1
  ! timeout 5 ./client/client 8 "$p40" "$tmpdir/s08" "$reg" </dev/null >/dev/null 2>&1
}

# ==============================================================================
# GRUPO B — Ligação, Specs e DEFINE (T09..T18)
# ==============================================================================

t09_connect_fractional_specs() {
  local reg="$tmpdir/r09"
  start_server 3 8 20 2.5 2 2 "$reg" "$tmpdir/srv09.log" || return 1
  printf "Q\n" | timeout 10 ./client/client 9 "$tmpdir/p09" "$tmpdir/s09" "$reg" >"$tmpdir/c09.out" 2>"$tmpdir/c09.err" &&
  grep -q "Servers       : 3" "$tmpdir/c09.out" &&
  grep -q "RAM / Server  : 8" "$tmpdir/c09.out" &&
  grep -q "Disk / Server : 20" "$tmpdir/c09.out" &&
  grep -q "CPUs / Server : 2.50" "$tmpdir/c09.out"
}

t10_connect_overwrites_stale_fifos() {
  local reg="$tmpdir/r10" p="$tmpdir/p10" s="$tmpdir/s10"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv10.log" || return 1
  touch "$p" "$s"
  printf "Q\n" | timeout 10 ./client/client 10 "$p" "$s" "$reg" >"$tmpdir/c10.out" 2>"$tmpdir/c10.err" &&
  grep -q "CloudIST - Connected!" "$tmpdir/c10.out" &&
  [[ ! -e "$p" && ! -e "$s" ]]
}

t11_define_bad_exec() {
  local reg="$tmpdir/r11"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv11.log" || return 1
  printf "D bad_ex %s /nao/existe/bin 1 1 1\nQ\n" "$tmpdir/entradas" |
    timeout 10 ./client/client 11 "$tmpdir/p11" "$tmpdir/s11" "$reg" >"$tmpdir/c11.out" 2>"$tmpdir/c11.err" &&
  grep -q "Error defining VM type bad_ex" "$tmpdir/c11.err"
}

t12_define_bad_input_dir() {
  local reg="$tmpdir/r12"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv12.log" || return 1
  printf "D bad_in /nao/existe/dir /bin/true 1 1 1\nQ\n" |
    timeout 10 ./client/client 12 "$tmpdir/p12" "$tmpdir/s12" "$reg" >"$tmpdir/c12.out" 2>"$tmpdir/c12.err" &&
  grep -q "Error defining VM type bad_in" "$tmpdir/c12.err"
}

t13_define_exec_is_directory() {
  local reg="$tmpdir/r13"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv13.log" || return 1
  printf "D dir_ex %s %s 1 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/entradas" |
    timeout 10 ./client/client 13 "$tmpdir/p13" "$tmpdir/s13" "$reg" >"$tmpdir/c13.out" 2>"$tmpdir/c13.err" &&
  grep -q "Error defining VM type dir_ex" "$tmpdir/c13.err"
}

t14_define_input_is_file() {
  local reg="$tmpdir/r14"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv14.log" || return 1
  printf "D file_in %s /bin/true 1 1 1\nQ\n" "$tmpdir/regular_file.txt" |
    timeout 10 ./client/client 14 "$tmpdir/p14" "$tmpdir/s14" "$reg" >"$tmpdir/c14.out" 2>"$tmpdir/c14.err" &&
  grep -q "Error defining VM type file_in" "$tmpdir/c14.err"
}

t15_define_duplicate_same_and_cross_client() {
  local reg="$tmpdir/r15"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv15.log" || return 1
  printf "D dup_vt %s /bin/true 1 1 1\nD dup_vt %s /bin/true 1 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/entradas" |
    timeout 10 ./client/client 15 "$tmpdir/p15a" "$tmpdir/s15a" "$reg" >"$tmpdir/c15a.out" 2>"$tmpdir/c15a.err" &&
  grep -q "Defined VM dup_vt" "$tmpdir/c15a.out" &&
  grep -q "Error defining VM type dup_vt" "$tmpdir/c15a.err" &&
  printf "D dup_vt %s /bin/true 1 1 1\nQ\n" "$tmpdir/entradas" |
    timeout 10 ./client/client 16 "$tmpdir/p15b" "$tmpdir/s15b" "$reg" >"$tmpdir/c15b.out" 2>"$tmpdir/c15b.err" &&
  grep -q "Error defining VM type dup_vt" "$tmpdir/c15b.err"
}

t16_define_relative_paths_and_fractional_cpu() {
  local reg="$tmpdir/r16"
  start_server 1 4 10 2 2 2 "$reg" "$tmpdir/srv16.log" || return 1
  cat >"$tmpdir/t16.conf" <<EOF
D rel_vt ./tests/fixtures/input ./tests/fixtures/worker_fast.sh 1 1 0.25
R res_rel rel_vt 1 1${TS}
A res_rel
E 300
L
EOF
  timeout 10 ./client/client 16 "$tmpdir/p16" "$tmpdir/s16" "$reg" "$tmpdir/t16.conf" >"$tmpdir/c16.out" 2>"$tmpdir/c16.err" &&
  grep -q "Defined VM rel_vt" "$tmpdir/c16.out" &&
  grep -q "Running reservation res_rel" "$tmpdir/c16.out"
}

t17_define_and_reserve_max_39char_ids() {
  local reg="$tmpdir/r17"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv17.log" || return 1
  local vt39="V12345678901234567890123456789012345678"
  local rs39="R12345678901234567890123456789012345678"
  (( ${#vt39} == 39 && ${#rs39} == 39 )) || return 1
  cat >"$tmpdir/t17.conf" <<EOF
D ${vt39} $tmpdir/entradas /bin/true 1 1 1
R ${rs39} ${vt39} 1 1${TS}
L
A ${rs39}
EOF
  timeout 10 ./client/client 17 "$tmpdir/p17" "$tmpdir/s17" "$reg" "$tmpdir/t17.conf" >"$tmpdir/c17.out" 2>"$tmpdir/c17.err" &&
  grep -q "Defined VM ${vt39}" "$tmpdir/c17.out" &&
  grep -q "Reserved ${rs39}" "$tmpdir/c17.out" &&
  grep -q "VM Type: ${vt39}" "$tmpdir/c17.out" &&
  grep -q "Running reservation ${rs39}" "$tmpdir/c17.out"
}

t18_define_max_vm_types_128_boundary() {
  local reg="$tmpdir/r18"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv18.log" || return 1
  local conf="$tmpdir/t18.conf"
  : >"$conf"
  for i in $(seq 1 129); do
    echo "D vt_${i} $tmpdir/entradas /bin/true 1 1 1" >>"$conf"
  done
  timeout 15 ./client/client 18 "$tmpdir/p18" "$tmpdir/s18" "$reg" "$conf" >"$tmpdir/c18.out" 2>"$tmpdir/c18.err" &&
  grep -q "Defined VM vt_128" "$tmpdir/c18.out" &&
  grep -q "Error defining VM type vt_129" "$tmpdir/c18.err" &&
  (( $(grep -c "Defined VM vt_" "$tmpdir/c18.out") == 128 ))
}

# ==============================================================================
# GRUPO C — RESERVE: Fronteiras, Multi-Item, Multi-Servidor e Atomicidade (T19..T29)
# ==============================================================================

t19_reserve_ram_boundaries() {
  local reg="$tmpdir/r19"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv19.log" || return 1
  printf "D ram2 %s /bin/true 2 1 1\nR r1 ram2 1 1%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 191 "$tmpdir/p19a" "$tmpdir/s19a" "$reg" >"$tmpdir/c19a.out" 2>"$tmpdir/c19a.err" &&
  grep -q "Reserved r1" "$tmpdir/c19a.out" &&
  printf "R r2 ram2 2 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 192 "$tmpdir/p19b" "$tmpdir/s19b" "$reg" >"$tmpdir/c19b.out" 2>"$tmpdir/c19b.err" &&
  grep -q "Reserved r2" "$tmpdir/c19b.out" &&
  printf "R r3 ram2 3 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 193 "$tmpdir/p19c" "$tmpdir/s19c" "$reg" >"$tmpdir/c19c.out" 2>"$tmpdir/c19c.err" &&
  grep -q "Error making reservation r3" "$tmpdir/c19c.err"
}

t20_reserve_disk_boundaries() {
  local reg="$tmpdir/r20"
  start_server 1 16 4 4 2 2 "$reg" "$tmpdir/srv20.log" || return 1
  printf "D d2 %s /bin/true 1 2 1\nR d_ok d2 2 1%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 201 "$tmpdir/p20a" "$tmpdir/s20a" "$reg" >"$tmpdir/c20a.out" 2>"$tmpdir/c20a.err" &&
  grep -q "Reserved d_ok" "$tmpdir/c20a.out" &&
  printf "R d_over d2 3 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 202 "$tmpdir/p20b" "$tmpdir/s20b" "$reg" >"$tmpdir/c20b.out" 2>"$tmpdir/c20b.err" &&
  grep -q "Error making reservation d_over" "$tmpdir/c20b.err"
}

t21_reserve_fractional_cpu_boundaries() {
  local reg="$tmpdir/r21"
  start_server 1 16 16 1.0 2 2 "$reg" "$tmpdir/srv21.log" || return 1
  printf "D c25 %s /bin/true 1 1 0.25\nR c_ok c25 4 1%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 211 "$tmpdir/p21a" "$tmpdir/s21a" "$reg" >"$tmpdir/c21a.out" 2>"$tmpdir/c21a.err" &&
  grep -q "Reserved c_ok" "$tmpdir/c21a.out" &&
  printf "R c_over c25 5 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 212 "$tmpdir/p21b" "$tmpdir/s21b" "$reg" >"$tmpdir/c21b.out" 2>"$tmpdir/c21b.err" &&
  grep -q "Error making reservation c_over" "$tmpdir/c21b.err"
}

t22_reserve_zero_amount() {
  local reg="$tmpdir/r22"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv22.log" || return 1
  printf "D zvt %s /bin/true 1 1 1\nR rz zvt 0 1%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 22 "$tmpdir/p22" "$tmpdir/s22" "$reg" >"$tmpdir/c22.out" 2>"$tmpdir/c22.err" &&
  grep -q "Error making reservation rz" "$tmpdir/c22.err"
}

t23_reserve_invalid_server_ids() {
  local reg="$tmpdir/r23"
  start_server 2 4 10 4 2 2 "$reg" "$tmpdir/srv23.log" || return 1
  printf "D svt %s /bin/true 1 1 1\nR rs0 svt 1 0%s\nR rs3 svt 1 3%s\nQ\n" "$tmpdir/entradas" "$TS" "$TS" |
    timeout 10 ./client/client 23 "$tmpdir/p23" "$tmpdir/s23" "$reg" >"$tmpdir/c23.out" 2>"$tmpdir/c23.err" &&
  grep -q "Error making reservation rs0" "$tmpdir/c23.err" &&
  grep -q "Error making reservation rs3" "$tmpdir/c23.err"
}

t24_reserve_unknown_vmtype() {
  local reg="$tmpdir/r24"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv24.log" || return 1
  printf "R runk nao_existe 1 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 24 "$tmpdir/p24" "$tmpdir/s24" "$reg" >"$tmpdir/c24.out" 2>"$tmpdir/c24.err" &&
  grep -q "Error making reservation runk" "$tmpdir/c24.err"
}

t25_reserve_multi_item_same_server_sum() {
  local reg="$tmpdir/r25"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv25.log" || return 1
  cat >"$tmpdir/t25.conf" <<EOF
D vta $tmpdir/entradas /bin/true 2 1 1
D vtb $tmpdir/entradas /bin/true 3 1 1
R r_sum_over vta 1 1 vtb 1 1${TS}
R r_sum_ok vta 1 1 vta 1 1${TS}
L
EOF
  timeout 10 ./client/client 25 "$tmpdir/p25" "$tmpdir/s25" "$reg" "$tmpdir/t25.conf" >"$tmpdir/c25.out" 2>"$tmpdir/c25.err" &&
  grep -q "Error making reservation r_sum_over" "$tmpdir/c25.err" &&
  grep -q "Reserved r_sum_ok" "$tmpdir/c25.out" &&
  (( $(grep -c "Server ID: 1 | State: RESERVED" "$tmpdir/c25.out") == 2 ))
}

t26_reserve_four_servers_distribution() {
  local reg="$tmpdir/r26"
  start_server 4 4 10 4 2 2 "$reg" "$tmpdir/srv26.log" || return 1
  cat >"$tmpdir/t26.conf" <<EOF
D v4 $tmpdir/entradas /bin/true 2 1 1
R r4s v4 1 1 v4 2 2 v4 1 3 v4 2 4${TS}
L
EOF
  timeout 10 ./client/client 26 "$tmpdir/p26" "$tmpdir/s26" "$reg" "$tmpdir/t26.conf" >"$tmpdir/c26.out" 2>"$tmpdir/c26.err" &&
  grep -q "Reserved r4s" "$tmpdir/c26.out" &&
  (( $(grep -c "Server ID: 1 | State: RESERVED" "$tmpdir/c26.out") == 1 )) &&
  (( $(grep -c "Server ID: 2 | State: RESERVED" "$tmpdir/c26.out") == 2 )) &&
  (( $(grep -c "Server ID: 3 | State: RESERVED" "$tmpdir/c26.out") == 1 )) &&
  (( $(grep -c "Server ID: 4 | State: RESERVED" "$tmpdir/c26.out") == 2 ))
}

t27_reserve_multiserver_atomic_rollback() {
  local reg="$tmpdir/r27"
  start_server 2 4 10 4 2 2 "$reg" "$tmpdir/srv27.log" || return 1
  cat >"$tmpdir/t27.conf" <<EOF
D vr $tmpdir/entradas /bin/true 2 1 1
R r_part vr 2 1 vr 3 2${TS}
R r_s1_full vr 2 1${TS}
L
EOF
  timeout 10 ./client/client 27 "$tmpdir/p27" "$tmpdir/s27" "$reg" "$tmpdir/t27.conf" >"$tmpdir/c27.out" 2>"$tmpdir/c27.err" &&
  grep -q "Error making reservation r_part" "$tmpdir/c27.err" &&
  grep -q "Reserved r_s1_full" "$tmpdir/c27.out" &&
  (( $(grep -c "Server ID: 1 | State: RESERVED" "$tmpdir/c27.out") == 2 ))
}

t28_one_reservation_per_session_after_run_and_finish() {
  local reg="$tmpdir/r28"
  start_server 1 8 16 4 2 2 "$reg" "$tmpdir/srv28.log" || return 1
  cat >"$tmpdir/t28.conf" <<EOF
D v1s $tmpdir/entradas /bin/true 1 1 1
R r_first v1s 1 1${TS}
R r_dup_pend v1s 1 1${TS}
A r_first
R r_dup_run v1s 1 1${TS}
E 400
R r_dup_done v1s 1 1${TS}
EOF
  timeout 10 ./client/client 28 "$tmpdir/p28" "$tmpdir/s28" "$reg" "$tmpdir/t28.conf" >"$tmpdir/c28.out" 2>"$tmpdir/c28.err" &&
  grep -q "Reserved r_first" "$tmpdir/c28.out" &&
  grep -q "Error making reservation r_dup_pend" "$tmpdir/c28.err" &&
  grep -q "Error making reservation r_dup_run" "$tmpdir/c28.err" &&
  grep -q "Error making reservation r_dup_done" "$tmpdir/c28.err"
}

t29_reserve_max_items_32_and_max_vms_128() {
  local reg="$tmpdir/r29"
  start_server 2 200 200 200 2 2 "$reg" "$tmpdir/srv29.log" || return 1
  local items32="" items33=""
  for i in $(seq 1 32); do items32+=" vtiny 1 1"; done
  items33="${items32} vtiny 1 1"

  cat >"$tmpdir/t29a.conf" <<EOF
D vtiny $tmpdir/entradas /bin/true 1 1 1
R r_129 vtiny 129 1${TS}
R r_33${items33}${TS}
R r_32${items32}${TS}
L
EOF
  timeout 10 ./client/client 29 "$tmpdir/p29" "$tmpdir/s29" "$reg" "$tmpdir/t29a.conf" >"$tmpdir/c29.out" 2>"$tmpdir/c29.err" &&
  grep -q "Error making reservation r_129" "$tmpdir/c29.err" &&
  grep -q "Invalid reserve command." "$tmpdir/c29.err" &&
  grep -q "Reserved r_32" "$tmpdir/c29.out" &&
  (( $(grep -c "State: RESERVED" "$tmpdir/c29.out") == 32 ))
}

# ==============================================================================
# GRUPO D — RUN (A), Isolamento, Erros e LIST (T30..T37)
# ==============================================================================

t30_run_error_paths_keep_pipe_aligned() {
  local reg="$tmpdir/r30"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv30.log" || return 1
  cat >"$tmpdir/t30.conf" <<EOF
D vr30 $tmpdir/entradas /bin/true 1 1 1
A sem_reserva
R r30 vr30 1 1${TS}
A outra_errada
A r30
A r30
L
EOF
  timeout 10 ./client/client 30 "$tmpdir/p30" "$tmpdir/s30" "$reg" "$tmpdir/t30.conf" >"$tmpdir/c30.out" 2>"$tmpdir/c30.err" &&
  grep -q "Failed to execute reservation sem_reserva." "$tmpdir/c30.err" &&
  grep -q "Failed to execute reservation outra_errada." "$tmpdir/c30.err" &&
  grep -q "Running reservation r30" "$tmpdir/c30.out" &&
  (( $(grep -c "Failed to execute reservation r30." "$tmpdir/c30.err") == 1 )) &&
  grep -q "show list" "$tmpdir/c30.out"
}

t31_vm_nested_input_isolation() {
  local reg="$tmpdir/r31"
  local mdir="$tmpdir/m31"
  mkdir -p "$mdir"
  cat >"$tmpdir/vm_iso_edit.sh" <<EOF
#!/bin/sh
val=\$(cat a/b/data.txt)
if [ "\$val" != "orig-data" ]; then
  exit 3
fi
echo "modified-\$\$" > a/b/data.txt
sleep 0.3
echo "ok" > "$mdir/ok_\$\$.txt"
EOF
  chmod +x "$tmpdir/vm_iso_edit.sh"

  start_server 1 8 16 4 2 2 "$reg" "$tmpdir/srv31.log" || return 1
  cat >"$tmpdir/t31.conf" <<EOF
D v_iso $tmpdir/nested $tmpdir/vm_iso_edit.sh 1 1 1
R r_iso v_iso 3 1${TS}
A r_iso
E 1400
EOF
  timeout 10 ./client/client 31 "$tmpdir/p31" "$tmpdir/s31" "$reg" "$tmpdir/t31.conf" >"$tmpdir/c31.out" 2>"$tmpdir/c31.err" &&
  (( $(find "$mdir" -name 'ok_*.txt' | wc -l) == 3 )) &&
  [[ "$(cat "$tmpdir/nested/a/b/data.txt")" == "orig-data" ]] &&
  [[ ! -d /tmp/CloudIST/r_iso ]]
}

t32_vm_nonzero_exit_still_reaped_and_freed() {
  local reg="$tmpdir/r32"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv32.log" || return 1
  cat >"$tmpdir/t32a.conf" <<EOF
D vfail $tmpdir/entradas $tmpdir/vm_fail42.sh 4 1 1
R r_fail vfail 1 1${TS}
A r_fail
E 1300
L
EOF
  timeout 10 ./client/client 321 "$tmpdir/p32a" "$tmpdir/s32a" "$reg" "$tmpdir/t32a.conf" >"$tmpdir/c32a.out" 2>"$tmpdir/c32a.err" &&
  ! grep -q "VM ID :" "$tmpdir/c32a.out" &&
  printf "R r_after vfail 1 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 322 "$tmpdir/p32b" "$tmpdir/s32b" "$reg" >"$tmpdir/c32b.out" 2>"$tmpdir/c32b.err" &&
  grep -q "Reserved r_after" "$tmpdir/c32b.out"
}

t33_list_empty_datacenter() {
  local reg="$tmpdir/r33"
  start_server 2 4 10 4 2 2 "$reg" "$tmpdir/srv33.log" || return 1
  printf "L\nQ\n" | timeout 10 ./client/client 33 "$tmpdir/p33" "$tmpdir/s33" "$reg" >"$tmpdir/c33.out" 2>"$tmpdir/c33.err" &&
  grep -q "show list" "$tmpdir/c33.out" &&
  ! grep -q "VM ID :" "$tmpdir/c33.out"
}

t34_list_cross_client_mixed_reserved_and_running() {
  local reg="$tmpdir/r34"
  start_server 2 8 16 4 2 3 "$reg" "$tmpdir/srv34.log" || return 1
  printf "D vm34 %s %s 2 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_slow.sh" |
    timeout 10 ./client/client 340 "$tmpdir/p340" "$tmpdir/s340" "$reg" >/dev/null 2>&1 || return 1

  # Cliente A fica ligado com reserva PENDING no srv 1
  local cA_in="$tmpdir/c34a.in"
  mkfifo "$cA_in"
  exec 3<>"$cA_in"
  stdbuf -oL ./client/client 341 "$tmpdir/p341" "$tmpdir/s341" "$reg" <&3 >"$tmpdir/c34a.out" 2>"$tmpdir/c34a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c34a.out" "CloudIST - Connected!" 80 || return 1
  printf "R r34_pend vm34 1 1%s\n" "$TS" >&3
  wait_pattern "$tmpdir/c34a.out" "Reserved r34_pend" 80 || return 1

  # Cliente B arranca reserva RUNNING no srv 2 e sai
  printf "R r34_run vm34 1 2%s\nA r34_run\nQ\n" "$TS" |
    timeout 10 ./client/client 342 "$tmpdir/p342" "$tmpdir/s342" "$reg" >"$tmpdir/c34b.out" 2>"$tmpdir/c34b.err" || return 1

  # Cliente C lista e tem de ver AMBAS
  printf "L\nQ\n" | timeout 10 ./client/client 343 "$tmpdir/p343" "$tmpdir/s343" "$reg" >"$tmpdir/c34c.out" 2>"$tmpdir/c34c.err" || return 1
  printf "Q\n" >&3
  exec 3>&-
  wait "$pA"

  grep -q "VM ID : r34_pend_1 | VM Type: vm34 | Server ID: 1 | State: RESERVED" "$tmpdir/c34c.out" &&
  grep -q "VM ID : r34_run_1 | VM Type: vm34 | Server ID: 2 | State: RUNNING" "$tmpdir/c34c.out"
}

t35_clean_disconnect_pending_vs_running() {
  local reg="$tmpdir/r35"
  local mdir="$tmpdir/m35"
  mkdir -p "$mdir"
  cat >"$tmpdir/vm_m35.sh" <<EOF
#!/bin/sh
sleep 1.0
echo "done" > "$mdir/done.txt"
EOF
  chmod +x "$tmpdir/vm_m35.sh"

  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv35.log" || return 1
  # PENDING + Q -> deve libertar 4/4 GB
  printf "D vm35 %s %s 4 1 1\nR r35p vm35 1 1%s\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_m35.sh" "$TS" |
    timeout 10 ./client/client 351 "$tmpdir/p35a" "$tmpdir/s35a" "$reg" >"$tmpdir/c35a.out" 2>"$tmpdir/c35a.err" || return 1

  # RUNNING + Q -> deve conseguir reservar 4/4 GB e VM tem de terminar após cliente sair
  local t0 dt
  t0=$(now_ms)
  printf "R r35r vm35 1 1%s\nA r35r\nQ\n" "$TS" |
    timeout 10 ./client/client 352 "$tmpdir/p35b" "$tmpdir/s35b" "$reg" >"$tmpdir/c35b.out" 2>"$tmpdir/c35b.err" || return 1
  dt=$(( $(now_ms) - t0 ))
  (( dt < 700 )) || return 1
  grep -q "Running reservation r35r" "$tmpdir/c35b.out" || return 1
  sleep 1.4
  [[ -f "$mdir/done.txt" ]]
}

t36_parser_comments_blank_help_invalid_eof() {
  local reg="$tmpdir/r36"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv36.log" || return 1
  cat >"$tmpdir/t36.conf" <<EOF
# comentario inicial

H
E 0
X comando_invalido
D vt36 $tmpdir/entradas /bin/true 1 1 1
# outro comentario
R r36 vt36 1 1${TS}
L
EOF
  # Sem Q no fim -> testa EOF no .conf
  timeout 10 ./client/client 361 "$tmpdir/p36a" "$tmpdir/s36a" "$reg" "$tmpdir/t36.conf" >"$tmpdir/c36a.out" 2>"$tmpdir/c36a.err" &&
  grep -q "Available commands:" "$tmpdir/c36a.out" &&
  grep -q "Invalid command." "$tmpdir/c36a.err" &&
  grep -q "Reserved r36" "$tmpdir/c36a.out" &&
  # Sem Q no stdin (EOF direto)
  printf "L\n" | timeout 10 ./client/client 362 "$tmpdir/p36b" "$tmpdir/s36b" "$reg" >"$tmpdir/c36b.out" 2>"$tmpdir/c36b.err" &&
  ! grep -q "r36_1" "$tmpdir/c36b.out"
}

t37_reuse_reservation_id_after_cleanup_and_finish() {
  local reg="$tmpdir/r37"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv37.log" || return 1
  # 1: PENDING -> sai -> limpa
  printf "D v37 %s /bin/true 2 1 1\nR same_id v37 1 1%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 371 "$tmpdir/p37a" "$tmpdir/s37a" "$reg" >"$tmpdir/c37a.out" 2>"$tmpdir/c37a.err" &&
  grep -q "Reserved same_id" "$tmpdir/c37a.out" &&
  # 2: Reutiliza same_id -> executa -> termina
  printf "R same_id v37 1 1%s\nA same_id\nE 400\nQ\n" "$TS" |
    timeout 10 ./client/client 372 "$tmpdir/p37b" "$tmpdir/s37b" "$reg" >"$tmpdir/c37b.out" 2>"$tmpdir/c37b.err" &&
  grep -q "Running reservation same_id" "$tmpdir/c37b.out" &&
  # 3: Reutiliza same_id outra vez
  printf "R same_id v37 1 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 373 "$tmpdir/p37c" "$tmpdir/s37c" "$reg" >"$tmpdir/c37c.out" 2>"$tmpdir/c37c.err" &&
  grep -q "Reserved same_id" "$tmpdir/c37c.out"
}

# ==============================================================================
# GRUPO E — Concorrência, Pool max_clients, Races e Falhas (T38..T45)
# ==============================================================================

t38_max_clients_1_serializes_4_clients() {
  local reg="$tmpdir/r38"
  start_server 1 4 10 4 2 1 "$reg" "$tmpdir/srv38.log" || return 1
  local t0 pids=()
  t0=$(now_ms)
  for i in 1 2 3 4; do
    echo "E 350" >"$tmpdir/t38_${i}.conf"
    timeout 15 ./client/client "$((380+i))" "$tmpdir/p38_${i}" "$tmpdir/s38_${i}" "$reg" "$tmpdir/t38_${i}.conf" \
      >"$tmpdir/c38_${i}.out" 2>"$tmpdir/c38_${i}.err" &
    pids+=("$!")
  done
  for p in "${pids[@]}"; do wait "$p" || return 1; done
  local dt=$(( $(now_ms) - t0 ))
  # 4 x 350ms em série tem de ser >= 1200ms
  (( dt >= 1200 ))
}

t39_guide_test2_concurrent_l_and_third_client_blocking() {
  local reg="$tmpdir/r39"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv39.log" || return 1
  echo "E ${GUIDE_WAIT_MS}" >"$tmpdir/t39_wait.conf"
  mkfifo "$tmpdir/c39_11.in" "$tmpdir/c39_13.in"

  exec 3<>"$tmpdir/c39_11.in"
  stdbuf -oL ./client/client 391 "$tmpdir/p391" "$tmpdir/s391" "$reg" <&3 >"$tmpdir/c391.out" 2>"$tmpdir/c391.err" &
  local p11=$!
  bg_pids+=("$p11")
  wait_pattern "$tmpdir/c391.out" "CloudIST - Connected!" 80 || return 1

  stdbuf -oL ./client/client 392 "$tmpdir/p392" "$tmpdir/s392" "$reg" "$tmpdir/t39_wait.conf" >"$tmpdir/c392.out" 2>"$tmpdir/c392.err" &
  local p12=$!
  bg_pids+=("$p12")
  wait_pattern "$tmpdir/c392.out" "CloudIST - Connected!" 80 || return 1

  exec 4<>"$tmpdir/c39_13.in"
  stdbuf -oL ./client/client 393 "$tmpdir/p393" "$tmpdir/s393" "$reg" <&4 >"$tmpdir/c393.out" 2>"$tmpdir/c393.err" &
  local p13=$!
  bg_pids+=("$p13")

  sleep 0.2
  printf "L\n" >&3
  wait_pattern "$tmpdir/c391.out" "show list" 50 || return 1
  kill -0 "$p12" 2>/dev/null || return 1
  ! grep -q "CloudIST - Connected!" "$tmpdir/c393.out" 2>/dev/null || return 1

  wait "$p12" || return 1
  wait_pattern "$tmpdir/c393.out" "CloudIST - Connected!" 80 || return 1

  printf "Q\n" >&3
  printf "Q\n" >&4
  exec 3>&-
  exec 4>&-
  wait "$p11" "$p13"
}

t40_concurrent_define_race_exact_one_winner() {
  local reg="$tmpdir/r40"
  start_server 1 8 16 4 4 8 "$reg" "$tmpdir/srv40.log" || return 1
  local pids=()
  for i in $(seq 1 8); do
    printf "D race_vt %s /bin/true 1 1 1\n" "$tmpdir/entradas" >"$tmpdir/t40_${i}.conf"
    timeout 15 ./client/client "$((400+i))" "$tmpdir/p40_${i}" "$tmpdir/s40_${i}" "$reg" "$tmpdir/t40_${i}.conf" \
      >"$tmpdir/c40_${i}.out" 2>"$tmpdir/c40_${i}.err" &
    pids+=("$!")
  done
  for p in "${pids[@]}"; do wait "$p" || return 1; done
  local ok_cnt=0 err_cnt=0
  for i in $(seq 1 8); do
    grep -q "Defined VM race_vt" "$tmpdir/c40_${i}.out" && ok_cnt=$((ok_cnt + 1))
    grep -q "Error defining VM type race_vt" "$tmpdir/c40_${i}.err" && err_cnt=$((err_cnt + 1))
  done
  (( ok_cnt == 1 && err_cnt == 7 ))
}

t41_resource_contention_6_clients_on_4gb_server() {
  local reg="$tmpdir/r41"
  start_server 1 4 10 4 4 4 "$reg" "$tmpdir/srv41.log" || return 1
  printf "D vc41 %s %s 2 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_med.sh" |
    timeout 10 ./client/client 410 "$tmpdir/p410" "$tmpdir/s410" "$reg" >/dev/null 2>&1 || return 1

  local pids=()
  for i in $(seq 1 6); do
    cat >"$tmpdir/t41_${i}.conf" <<EOF
R rc41_${i} vc41 1 1${TS}
A rc41_${i}
EOF
    timeout 25 ./client/client "$((410+i))" "$tmpdir/p41_${i}" "$tmpdir/s41_${i}" "$reg" "$tmpdir/t41_${i}.conf" \
      >"$tmpdir/c41_${i}.out" 2>"$tmpdir/c41_${i}.err" &
    pids+=("$!")
  done
  for i in "${!pids[@]}"; do
    wait "${pids[$i]}" || return 1
    grep -q "Running reservation rc41_$((i+1))" "$tmpdir/c41_$((i+1)).out" || return 1
  done
  sleep 1.2
  printf "L\nQ\n" | timeout 10 ./client/client 419 "$tmpdir/p419" "$tmpdir/s419" "$reg" >"$tmpdir/c419.out" 2>"$tmpdir/c419.err" &&
  ! grep -q "VM ID :" "$tmpdir/c419.out"
}

t42_sigkill_pending_frees_slot_and_ram() {
  local reg="$tmpdir/r42"
  start_server 1 4 10 4 2 1 "$reg" "$tmpdir/srv42.log" || return 1
  cat >"$tmpdir/t42a.conf" <<EOF
D v42 $tmpdir/entradas /bin/true 4 1 1
R r42p v42 1 1${TS}
E 15000
EOF
  stdbuf -oL ./client/client 421 "$tmpdir/p42a" "$tmpdir/s42a" "$reg" "$tmpdir/t42a.conf" >"$tmpdir/c42a.out" 2>"$tmpdir/c42a.err" &
  local kp=$!
  bg_pids+=("$kp")
  wait_pattern "$tmpdir/c42a.out" "Reserved r42p" 80 || return 1
  kill -9 "$kp"
  wait "$kp" 2>/dev/null || true
  rm -f "$tmpdir/p42a" "$tmpdir/s42a"

  printf "R r42_next v42 1 1%s\nL\nQ\n" "$TS" |
    timeout 10 ./client/client 422 "$tmpdir/p42b" "$tmpdir/s42b" "$reg" >"$tmpdir/c42b.out" 2>"$tmpdir/c42b.err" &&
  grep -q "Reserved r42_next" "$tmpdir/c42b.out" &&
  ! grep -q "r42p_1" "$tmpdir/c42b.out"
}

t43_sigterm_pending_frees_slot_and_ram() {
  local reg="$tmpdir/r43"
  start_server 1 4 10 4 2 1 "$reg" "$tmpdir/srv43.log" || return 1
  cat >"$tmpdir/t43a.conf" <<EOF
D v43 $tmpdir/entradas /bin/true 4 1 1
R r43p v43 1 1${TS}
E 15000
EOF
  stdbuf -oL ./client/client 431 "$tmpdir/p43a" "$tmpdir/s43a" "$reg" "$tmpdir/t43a.conf" >"$tmpdir/c43a.out" 2>"$tmpdir/c43a.err" &
  local kp=$!
  bg_pids+=("$kp")
  wait_pattern "$tmpdir/c43a.out" "Reserved r43p" 80 || return 1
  kill -TERM "$kp"
  wait "$kp" 2>/dev/null || true
  rm -f "$tmpdir/p43a" "$tmpdir/s43a"

  printf "R r43_next v43 1 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 432 "$tmpdir/p43b" "$tmpdir/s43b" "$reg" >"$tmpdir/c43b.out" 2>"$tmpdir/c43b.err" &&
  grep -q "Reserved r43_next" "$tmpdir/c43b.out"
}

t44_sigkill_running_vm_survives_to_completion() {
  local reg="$tmpdir/r44"
  local mdir="$tmpdir/m44"
  mkdir -p "$mdir"
  cat >"$tmpdir/vm_m44.sh" <<EOF
#!/bin/sh
sleep 1.1
echo "survived" > "$mdir/survived.txt"
EOF
  chmod +x "$tmpdir/vm_m44.sh"

  start_server 1 4 10 4 2 1 "$reg" "$tmpdir/srv44.log" || return 1
  cat >"$tmpdir/t44a.conf" <<EOF
D v44 $tmpdir/entradas $tmpdir/vm_m44.sh 4 1 1
R r44r v44 1 1${TS}
A r44r
E 15000
EOF
  stdbuf -oL ./client/client 441 "$tmpdir/p44a" "$tmpdir/s44a" "$reg" "$tmpdir/t44a.conf" >"$tmpdir/c44a.out" 2>"$tmpdir/c44a.err" &
  local kp=$!
  bg_pids+=("$kp")
  wait_pattern "$tmpdir/c44a.out" "Running reservation r44r" 80 || return 1
  kill -9 "$kp"
  wait "$kp" 2>/dev/null || true
  rm -f "$tmpdir/p44a" "$tmpdir/s44a"

  printf "L\nQ\n" | timeout 10 ./client/client 442 "$tmpdir/p44b" "$tmpdir/s44b" "$reg" >"$tmpdir/c44b.out" 2>"$tmpdir/c44b.err" &&
  grep -q "VM ID : r44r_1 | VM Type: v44 | Server ID: 1 | State: RUNNING" "$tmpdir/c44b.out" &&
  sleep 1.4 &&
  [[ -f "$mdir/survived.txt" ]]
}

t45_selective_cleanup_same_client_id_pending_and_running() {
  local reg="$tmpdir/r45"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv45.log" || return 1
  printf "D v45 %s %s 2 1 1\nR r45_run v45 1 1%s\nA r45_run\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_slow.sh" "$TS" |
    timeout 10 ./client/client 450 "$tmpdir/p45a" "$tmpdir/s45a" "$reg" >/dev/null 2>&1 || return 1
  printf "R r45_pend v45 1 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 450 "$tmpdir/p45b" "$tmpdir/s45b" "$reg" >"$tmpdir/c45b.out" 2>"$tmpdir/c45b.err" || return 1
  grep -q "Reserved r45_pend" "$tmpdir/c45b.out" || return 1

  printf "L\nQ\n" | timeout 10 ./client/client 451 "$tmpdir/p45c" "$tmpdir/s45c" "$reg" >"$tmpdir/c45c.out" 2>"$tmpdir/c45c.err" &&
  grep -q "r45_run_1" "$tmpdir/c45c.out" &&
  ! grep -q "r45_pend_1" "$tmpdir/c45c.out"
}

# ==============================================================================
# GRUPO F — Stress Pesado, Caos e Integridade do Servidor (T46..T50)
# ==============================================================================

t46_rapid_connect_disconnect_churn_25() {
  local reg="$tmpdir/r46"
  start_server 2 8 16 4 4 4 "$reg" "$tmpdir/srv46.log" || return 1
  local pids=()
  for i in $(seq 1 25); do
    printf "Q\n" | timeout 15 ./client/client "$((4600+i))" "$tmpdir/p46_${i}" "$tmpdir/s46_${i}" "$reg" \
      >"$tmpdir/c46_${i}.out" 2>"$tmpdir/c46_${i}.err" &
    pids+=("$!")
  done
  for i in "${!pids[@]}"; do
    local idx=$((i+1))
    wait "${pids[$i]}" || return 1
    grep -q "CloudIST - Connected!" "$tmpdir/c46_${idx}.out" || return 1
    [[ ! -e "$tmpdir/p46_${idx}" && ! -e "$tmpdir/s46_${idx}" ]] || return 1
  done
}

t47_concurrent_list_storm_during_vm_churn() {
  local reg="$tmpdir/r47"
  start_server 3 16 32 8 4 8 "$reg" "$tmpdir/srv47.log" || return 1
  printf "D v47 %s %s 1 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_fast.sh" |
    timeout 10 ./client/client 470 "$tmpdir/p470" "$tmpdir/s470" "$reg" >/dev/null 2>&1 || return 1

  local lconf="$tmpdir/t47_list.conf"
  : >"$lconf"
  for _ in $(seq 1 25); do echo "L" >>"$lconf"; done

  local pids=()
  for l in 1 2; do
    timeout 20 ./client/client "$((4700+l))" "$tmpdir/p47l_${l}" "$tmpdir/s47l_${l}" "$reg" "$lconf" \
      >"$tmpdir/c47l_${l}.out" 2>"$tmpdir/c47l_${l}.err" &
    pids+=("$!")
  done
  for w in $(seq 1 6); do
    local srv=$(( ((w - 1) % 3) + 1 ))
    cat >"$tmpdir/t47w_${w}.conf" <<EOF
R rw47_${w} v47 2 ${srv}${TS}
A rw47_${w}
E 150
L
EOF
    timeout 20 ./client/client "$((4710+w))" "$tmpdir/p47w_${w}" "$tmpdir/s47w_${w}" "$reg" "$tmpdir/t47w_${w}.conf" \
      >"$tmpdir/c47w_${w}.out" 2>"$tmpdir/c47w_${w}.err" &
    pids+=("$!")
  done

  for p in "${pids[@]}"; do wait "$p" || return 1; done
  (( $(grep -c "show list" "$tmpdir/c47l_1.out") == 25 )) &&
  (( $(grep -c "show list" "$tmpdir/c47l_2.out") == 25 ))
}

t48_chaos_10_clients_4_killed_midflight() {
  local reg="$tmpdir/r48"
  start_server 2 16 32 8 4 3 "$reg" "$tmpdir/srv48.log" || return 1
  printf "D v48 %s %s 2 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_fast.sh" |
    timeout 10 ./client/client 480 "$tmpdir/p480" "$tmpdir/s480" "$reg" >/dev/null 2>&1 || return 1

  local kill_pids=() surv_pids=()
  for k in 1 2 3 4; do
    if (( k <= 2 )); then
      printf "R rk48_%d v48 2 1%s\nE 15000\n" "$k" "$TS" >"$tmpdir/t48k_${k}.conf"
    else
      printf "R rk48_%d v48 1 2%s\nA rk48_%d\nE 15000\n" "$k" "$TS" "$k" >"$tmpdir/t48k_${k}.conf"
    fi
    stdbuf -oL ./client/client "$((4810+k))" "$tmpdir/p48k_${k}" "$tmpdir/s48k_${k}" "$reg" "$tmpdir/t48k_${k}.conf" \
      >"$tmpdir/c48k_${k}.out" 2>"$tmpdir/c48k_${k}.err" &
    kill_pids+=("$!")
    bg_pids+=("$!")
  done
  for s in $(seq 1 6); do
    local srv=$(( ((s - 1) % 2) + 1 ))
    printf "R rs48_%d v48 1 %d%s\nA rs48_%d\nL\n" "$s" "$srv" "$TS" "$s" >"$tmpdir/t48s_${s}.conf"
    timeout 25 ./client/client "$((4820+s))" "$tmpdir/p48s_${s}" "$tmpdir/s48s_${s}" "$reg" "$tmpdir/t48s_${s}.conf" \
      >"$tmpdir/c48s_${s}.out" 2>"$tmpdir/c48s_${s}.err" &
    surv_pids+=("$!")
  done

  sleep 0.35
  for kp in "${kill_pids[@]}"; do
    kill -9 "$kp" 2>/dev/null || true
    wait "$kp" 2>/dev/null || true
  done
  rm -f "$tmpdir"/p48k_* "$tmpdir"/s48k_*

  for i in "${!surv_pids[@]}"; do
    local idx=$((i+1))
    wait "${surv_pids[$i]}" || return 1
    grep -q "Running reservation rs48_${idx}" "$tmpdir/c48s_${idx}.out" || return 1
  done
  kill -0 "$server_pid" 2>/dev/null
}

t49_heavy_stress_30_clients_max5() {
  local reg="$tmpdir/r49"
  start_server 4 64 128 32 4 5 "$reg" "$tmpdir/srv49.log" || return 1
  local pids=()
  for i in $(seq 1 30); do
    local srv=$(( ((i - 1) % 4) + 1 ))
    cat >"$tmpdir/t49_${i}.conf" <<EOF
D vt49_${i} $tmpdir/entradas $tmpdir/vm_fast.sh 1 1 1
R res49_${i} vt49_${i} 1 ${srv}${TS}
A res49_${i}
L
EOF
    timeout 45 ./client/client "$((4900+i))" "$tmpdir/p49_${i}" "$tmpdir/s49_${i}" "$reg" "$tmpdir/t49_${i}.conf" \
      >"$tmpdir/c49_${i}.out" 2>"$tmpdir/c49_${i}.err" &
    pids+=("$!")
  done

  for i in "${!pids[@]}"; do
    local idx=$((i+1))
    wait "${pids[$i]}" || return 1
    grep -q "Running reservation res49_${idx}" "$tmpdir/c49_${idx}.out" || return 1
    grep -q "show list" "$tmpdir/c49_${idx}.out" || return 1
  done

  sleep 1.3
  printf "L\nQ\n" | timeout 10 ./client/client 4999 "$tmpdir/p4999" "$tmpdir/s4999" "$reg" >"$tmpdir/c4999.out" 2>"$tmpdir/c4999.err" &&
  ! grep -q "VM ID :" "$tmpdir/c4999.out"
}

t50_server_fd_leak_and_zombie_check() {
  local reg="$tmpdir/r50"
  start_server 2 16 32 8 4 4 "$reg" "$tmpdir/srv50.log" || return 1
  sleep 0.1
  local base_fds
  base_fds=$(ls -1 "/proc/${server_pid}/fd" | wc -l)

  printf "D v50 %s %s 1 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_fast.sh" |
    timeout 10 ./client/client 500 "$tmpdir/p500" "$tmpdir/s500" "$reg" >/dev/null 2>&1 || return 1

  # 15 sessões normais + 5 mortas com kill -9
  local pids=()
  for i in $(seq 1 15); do
    printf "R r50_%d v50 1 1%s\nA r50_%d\nL\n" "$i" "$TS" "$i" >"$tmpdir/t50_${i}.conf"
    timeout 20 ./client/client "$((5000+i))" "$tmpdir/p50_${i}" "$tmpdir/s50_${i}" "$reg" "$tmpdir/t50_${i}.conf" \
      >"$tmpdir/c50_${i}.out" 2>"$tmpdir/c50_${i}.err" &
    pids+=("$!")
  done
  for p in "${pids[@]}"; do wait "$p" || return 1; done

  for k in 1 2 3 4 5; do
    printf "R r50k_%d v50 1 2%s\nE 15000\n" "$k" "$TS" >"$tmpdir/t50k_${k}.conf"
    stdbuf -oL ./client/client "$((5050+k))" "$tmpdir/p50k_${k}" "$tmpdir/s50k_${k}" "$reg" "$tmpdir/t50k_${k}.conf" \
      >"$tmpdir/c50k_${k}.out" 2>"$tmpdir/c50k_${k}.err" &
    local kp=$!
    wait_pattern "$tmpdir/c50k_${k}.out" "Reserved r50k_${k}" 60 || return 1
    kill -9 "$kp"
    wait "$kp" 2>/dev/null || true
    rm -f "$tmpdir/p50k_${k}" "$tmpdir/s50k_${k}"
  done

  sleep 1.3
  local after_fds zombies
  after_fds=$(ls -1 "/proc/${server_pid}/fd" | wc -l)
  zombies=$(ps -o stat= --ppid "$server_pid" 2>/dev/null | grep -c '^Z' || true)

  (( after_fds == base_fds )) || {
    echo "  FD leak detetado: baseline=${base_fds}, depois=${after_fds}" >&2
    return 1
  }
  (( zombies == 0 )) || {
    echo "  Processos zombie detetados: ${zombies}" >&2
    return 1
  }
  printf "L\nQ\n" | timeout 10 ./client/client 5099 "$tmpdir/p5099" "$tmpdir/s5099" "$reg" >"$tmpdir/c5099.out" 2>"$tmpdir/c5099.err" &&
  ! grep -q "VM ID :" "$tmpdir/c5099.out"
}

# ==============================================================================
# GRUPO G — Exercício 2: SIGUSR1 e Timeouts (--ex2: T51..T56)
# ==============================================================================

t51_ex2_sigusr1_idle_pending_frees_ram() {
  local reg="$tmpdir/r51"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv51.log" || return 1
  printf "D v51 %s /bin/true 2 1 1\nQ\n" "$tmpdir/entradas" |
    timeout 10 ./client/client 510 "$tmpdir/p510" "$tmpdir/s510" "$reg" >/dev/null 2>&1 || return 1

  mkfifo "$tmpdir/c51a.in" "$tmpdir/c51b.in"
  exec 5<>"$tmpdir/c51a.in"
  stdbuf -oL ./client/client 511 "$tmpdir/p51a" "$tmpdir/s51a" "$reg" <&5 >"$tmpdir/c51a.out" 2>"$tmpdir/c51a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c51a.out" "CloudIST - Connected!" 80 || return 1
  printf "R r51s v51 2 1 60\n" >&5
  wait_pattern "$tmpdir/c51a.out" "Reserved r51s" 80 || return 1

  kill -USR1 "$pA"
  local ok=0
  for _ in $(seq 1 40); do
    kill -0 "$pA" 2>/dev/null || { ok=1; break; }
    sleep 0.05
  done
  wait "$pA" 2>/dev/null || true
  exec 5>&-
  (( ok == 1 )) && [[ -s "$tmpdir/c51a.err" ]] || return 1

  sleep 0.2
  printf "L\nR r51after v51 2 1 60\nQ\n" |
    timeout 10 ./client/client 512 "$tmpdir/p51b" "$tmpdir/s51b" "$reg" >"$tmpdir/c51b.out" 2>"$tmpdir/c51b.err" &&
  ! grep -q "r51s_" "$tmpdir/c51b.out" &&
  grep -q "Reserved r51after" "$tmpdir/c51b.out"
}

t52_ex2_sigusr1_interrupts_wait_15s() {
  local reg="$tmpdir/r52"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv52.log" || return 1
  echo "E 15000" >"$tmpdir/t52.conf"
  local t0
  t0=$(now_ms)
  stdbuf -oL ./client/client 521 "$tmpdir/p52" "$tmpdir/s52" "$reg" "$tmpdir/t52.conf" >"$tmpdir/c52.out" 2>"$tmpdir/c52.err" &
  local p=$!
  bg_pids+=("$p")
  wait_pattern "$tmpdir/c52.out" "Waiting" 80 || return 1
  sleep 0.25
  kill -USR1 "$p"
  local ok=0
  for _ in $(seq 1 40); do
    kill -0 "$p" 2>/dev/null || { ok=1; break; }
    sleep 0.05
  done
  local dt=$(( $(now_ms) - t0 ))
  wait "$p" 2>/dev/null || true
  (( ok == 1 && dt < 4000 )) && [[ -s "$tmpdir/c52.err" ]]
}

t53_ex2_server_timeout_sigterm() {
  local reg="$tmpdir/r53"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv53.log" || return 1
  cat >"$tmpdir/t53.conf" <<EOF
D v53 $tmpdir/entradas $tmpdir/vm_sleep15.sh 2 1 1
R r53 v53 1 1 2
A r53
E 10000
EOF
  local t0 dt
  t0=$(now_ms)
  timeout 12 ./client/client 531 "$tmpdir/p53" "$tmpdir/s53" "$reg" "$tmpdir/t53.conf" >"$tmpdir/c53.out" 2>"$tmpdir/c53.err" || true
  dt=$(( $(now_ms) - t0 ))
  (( dt >= 1800 && dt < 7000 )) && [[ -s "$tmpdir/c53.err" ]] &&
  sleep 0.4 &&
  printf "L\nQ\n" | timeout 10 ./client/client 532 "$tmpdir/p53b" "$tmpdir/s53b" "$reg" >"$tmpdir/c53b.out" 2>"$tmpdir/c53b.err" &&
  ! grep -q "r53_" "$tmpdir/c53b.out"
}

t54_ex2_server_timeout_sigkill_after_2s_grace() {
  local reg="$tmpdir/r54"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv54.log" || return 1
  cat >"$tmpdir/t54.conf" <<EOF
D v54 $tmpdir/entradas $tmpdir/vm_stubborn.sh 2 1 1
R r54 v54 1 1 2
A r54
E 12000
EOF
  local t0 dt
  t0=$(now_ms)
  timeout 14 ./client/client 541 "$tmpdir/p54" "$tmpdir/s54" "$reg" "$tmpdir/t54.conf" >"$tmpdir/c54.out" 2>"$tmpdir/c54.err" || true
  dt=$(( $(now_ms) - t0 ))
  (( dt >= 3600 && dt < 8500 )) && [[ -s "$tmpdir/c54.err" ]] &&
  sleep 0.4 &&
  printf "L\nQ\n" | timeout 10 ./client/client 542 "$tmpdir/p54b" "$tmpdir/s54b" "$reg" >"$tmpdir/c54b.out" 2>"$tmpdir/c54b.err" &&
  ! grep -q "r54_" "$tmpdir/c54b.out"
}

t55_ex2_vm_finishes_before_timeout_no_signal() {
  local reg="$tmpdir/r55"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv55.log" || return 1
  cat >"$tmpdir/t55.conf" <<EOF
D v55 $tmpdir/entradas $tmpdir/vm_fast.sh 2 1 1
R r55 v55 1 1 4
A r55
E 1000
L
EOF
  timeout 10 ./client/client 551 "$tmpdir/p55" "$tmpdir/s55" "$reg" "$tmpdir/t55.conf" >"$tmpdir/c55.out" 2>"$tmpdir/c55.err" &&
  [[ ! -s "$tmpdir/c55.err" ]] &&
  ! grep -q "VM ID :" "$tmpdir/c55.out"
}

t56_ex2_sigusr1_isolation_between_two_clients() {
  local reg="$tmpdir/r56"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv56.log" || return 1
  mkfifo "$tmpdir/c56b.in"
  exec 6<>"$tmpdir/c56b.in"
  stdbuf -oL ./client/client 562 "$tmpdir/p56b" "$tmpdir/s56b" "$reg" <&6 >"$tmpdir/c56b.out" 2>"$tmpdir/c56b.err" &
  local pB=$!
  bg_pids+=("$pB")
  wait_pattern "$tmpdir/c56b.out" "CloudIST - Connected!" 80 || return 1

  cat >"$tmpdir/t56a.conf" <<EOF
D v56 $tmpdir/entradas $tmpdir/vm_sleep15.sh 2 1 1
R r56 v56 1 1 2
A r56
E 10000
EOF
  timeout 12 ./client/client 561 "$tmpdir/p56a" "$tmpdir/s56a" "$reg" "$tmpdir/t56a.conf" >"$tmpdir/c56a.out" 2>"$tmpdir/c56a.err" || true

  [[ -s "$tmpdir/c56a.err" ]] &&
  kill -0 "$pB" 2>/dev/null &&
  printf "L\nQ\n" >&6 &&
  exec 6>&- &&
  wait "$pB" &&
  grep -q "show list" "$tmpdir/c56b.out"
}

# ==============================================================================
# GRUPO H — Testes Adicionais Estilo Guião Oficial (T57..T72)
# ==============================================================================

t57_dual_boundary_ram_and_disk() {
  local reg="$tmpdir/r57"
  start_server 1 4 4 4 2 2 "$reg" "$tmpdir/srv57.log" || return 1
  printf "D rd22 %s /bin/true 2 2 1\nD rd23 %s /bin/true 2 3 1\nR r_exact rd22 2 1%s\nQ\n" \
    "$tmpdir/entradas" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 571 "$tmpdir/p57a" "$tmpdir/s57a" "$reg" >"$tmpdir/c57a.out" 2>"$tmpdir/c57a.err" &&
  grep -q "Reserved r_exact" "$tmpdir/c57a.out" &&
  printf "R r_over_both rd22 3 1%s\nR r_over_disk rd23 2 1%s\nQ\n" "$TS" "$TS" |
    timeout 10 ./client/client 572 "$tmpdir/p57b" "$tmpdir/s57b" "$reg" >"$tmpdir/c57b.out" 2>"$tmpdir/c57b.err" &&
  grep -q "Error making reservation r_over_both" "$tmpdir/c57b.err" &&
  grep -q "Error making reservation r_over_disk" "$tmpdir/c57b.err"
}

t58_exact_binary_fraction_cpu_0125() {
  local reg="$tmpdir/r58"
  start_server 1 16 16 1.0 2 2 "$reg" "$tmpdir/srv58.log" || return 1
  printf "D c125 %s /bin/true 1 1 0.125\nR c8 c125 8 1%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 581 "$tmpdir/p58a" "$tmpdir/s58a" "$reg" >"$tmpdir/c58a.out" 2>"$tmpdir/c58a.err" &&
  grep -q "Reserved c8" "$tmpdir/c58a.out" &&
  printf "R c9 c125 9 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 582 "$tmpdir/p58b" "$tmpdir/s58b" "$reg" >"$tmpdir/c58b.out" 2>"$tmpdir/c58b.err" &&
  grep -q "Error making reservation c9" "$tmpdir/c58b.err"
}

t59_server1_full_does_not_block_server2() {
  local reg="$tmpdir/r59"
  start_server 2 4 10 4 2 2 "$reg" "$tmpdir/srv59.log" || return 1
  printf "D v59 %s /bin/true 2 1 1\nQ\n" "$tmpdir/entradas" |
    timeout 10 ./client/client 590 "$tmpdir/p590" "$tmpdir/s590" "$reg" >/dev/null 2>&1 || return 1

  mkfifo "$tmpdir/c59a.in"
  exec 3<>"$tmpdir/c59a.in"
  stdbuf -oL ./client/client 591 "$tmpdir/p59a" "$tmpdir/s59a" "$reg" <&3 >"$tmpdir/c59a.out" 2>"$tmpdir/c59a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c59a.out" "CloudIST - Connected!" 80 || return 1
  printf "R r59_s1 v59 2 1%s\n" "$TS" >&3
  wait_pattern "$tmpdir/c59a.out" "Reserved r59_s1" 80 || return 1

  local t0 dt
  t0=$(now_ms)
  printf "R r59_s2 v59 2 2%s\nL\nQ\n" "$TS" |
    timeout 10 ./client/client 592 "$tmpdir/p59b" "$tmpdir/s59b" "$reg" >"$tmpdir/c59b.out" 2>"$tmpdir/c59b.err" || return 1
  dt=$(( $(now_ms) - t0 ))

  printf "Q\n" >&3
  exec 3>&-
  wait "$pA"
  (( dt < 700 )) && grep -q "Reserved r59_s2" "$tmpdir/c59b.out"
}

t60_guide2_variant_full_d_r_l_during_wait() {
  local reg="$tmpdir/r60"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv60.log" || return 1
  echo "E 1200" >"$tmpdir/t60_wait.conf"
  mkfifo "$tmpdir/c60a.in" "$tmpdir/c60c.in"

  exec 3<>"$tmpdir/c60a.in"
  stdbuf -oL ./client/client 601 "$tmpdir/p60a" "$tmpdir/s60a" "$reg" <&3 >"$tmpdir/c60a.out" 2>"$tmpdir/c60a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c60a.out" "CloudIST - Connected!" 80 || return 1

  stdbuf -oL ./client/client 602 "$tmpdir/p60b" "$tmpdir/s60b" "$reg" "$tmpdir/t60_wait.conf" >"$tmpdir/c60b.out" 2>"$tmpdir/c60b.err" &
  local pB=$!
  bg_pids+=("$pB")
  wait_pattern "$tmpdir/c60b.out" "CloudIST - Connected!" 80 || return 1

  exec 4<>"$tmpdir/c60c.in"
  stdbuf -oL ./client/client 603 "$tmpdir/p60c" "$tmpdir/s60c" "$reg" <&4 >"$tmpdir/c60c.out" 2>"$tmpdir/c60c.err" &
  local pC=$!
  bg_pids+=("$pC")
  sleep 0.2

  # Durante espera de B, A executa D + R + L completos
  printf "D v60 %s /bin/true 2 1 1\nR r60 v60 1 1%s\nL\n" "$tmpdir/entradas" "$TS" >&3
  wait_pattern "$tmpdir/c60a.out" "State: RESERVED" 60 || return 1
  kill -0 "$pB" 2>/dev/null || return 1
  ! grep -q "CloudIST - Connected!" "$tmpdir/c60c.out" 2>/dev/null || return 1

  wait "$pB" || return 1
  wait_pattern "$tmpdir/c60c.out" "CloudIST - Connected!" 80 || return 1
  printf "Q\n" >&3
  printf "Q\n" >&4
  exec 3>&-
  exec 4>&-
  wait "$pA" "$pC"
}

t61_guide2_variant_first_client_frees_slot_early() {
  local reg="$tmpdir/r61"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv61.log" || return 1
  echo "E 1600" >"$tmpdir/t61_wait.conf"
  mkfifo "$tmpdir/c61a.in" "$tmpdir/c61c.in"

  exec 3<>"$tmpdir/c61a.in"
  stdbuf -oL ./client/client 611 "$tmpdir/p61a" "$tmpdir/s61a" "$reg" <&3 >"$tmpdir/c61a.out" 2>"$tmpdir/c61a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c61a.out" "CloudIST - Connected!" 80 || return 1

  stdbuf -oL ./client/client 612 "$tmpdir/p61b" "$tmpdir/s61b" "$reg" "$tmpdir/t61_wait.conf" >"$tmpdir/c61b.out" 2>"$tmpdir/c61b.err" &
  local pB=$!
  bg_pids+=("$pB")
  wait_pattern "$tmpdir/c61b.out" "CloudIST - Connected!" 80 || return 1

  exec 4<>"$tmpdir/c61c.in"
  stdbuf -oL ./client/client 613 "$tmpdir/p61c" "$tmpdir/s61c" "$reg" <&4 >"$tmpdir/c61c.out" 2>"$tmpdir/c61c.err" &
  local pC=$!
  bg_pids+=("$pC")
  sleep 0.2

  # Cliente A sai primeiro -> Cliente C tem de entrar ENQUANTO B ainda espera!
  printf "Q\n" >&3
  exec 3>&-
  wait "$pA" || return 1

  wait_pattern "$tmpdir/c61c.out" "CloudIST - Connected!" 50 || return 1
  kill -0 "$pB" 2>/dev/null || return 1

  printf "Q\n" >&4
  exec 4>&-
  wait "$pC" "$pB"
}

t62_guide2_variant_two_waiters_admitted_one_by_one() {
  local reg="$tmpdir/r62"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv62.log" || return 1
  mkfifo "$tmpdir/c62a.in" "$tmpdir/c62b.in" "$tmpdir/c62c.in" "$tmpdir/c62d.in"

  exec 3<>"$tmpdir/c62a.in"
  stdbuf -oL ./client/client 621 "$tmpdir/p62a" "$tmpdir/s62a" "$reg" <&3 >"$tmpdir/c62a.out" 2>"$tmpdir/c62a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c62a.out" "CloudIST - Connected!" 80 || return 1

  exec 4<>"$tmpdir/c62b.in"
  stdbuf -oL ./client/client 622 "$tmpdir/p62b" "$tmpdir/s62b" "$reg" <&4 >"$tmpdir/c62b.out" 2>"$tmpdir/c62b.err" &
  local pB=$!
  bg_pids+=("$pB")
  wait_pattern "$tmpdir/c62b.out" "CloudIST - Connected!" 80 || return 1

  exec 5<>"$tmpdir/c62c.in"
  stdbuf -oL ./client/client 623 "$tmpdir/p62c" "$tmpdir/s62c" "$reg" <&5 >"$tmpdir/c62c.out" 2>"$tmpdir/c62c.err" &
  local pC=$!
  bg_pids+=("$pC")

  exec 6<>"$tmpdir/c62d.in"
  stdbuf -oL ./client/client 624 "$tmpdir/p62d" "$tmpdir/s62d" "$reg" <&6 >"$tmpdir/c62d.out" 2>"$tmpdir/c62d.err" &
  local pD=$!
  bg_pids+=("$pD")

  sleep 0.25
  ! grep -q "CloudIST - Connected!" "$tmpdir/c62c.out" 2>/dev/null || return 1
  ! grep -q "CloudIST - Connected!" "$tmpdir/c62d.out" 2>/dev/null || return 1

  # Liberta 1 vaga -> exatamente 1 entre C e D entra
  printf "Q\n" >&3
  exec 3>&-
  wait "$pA" || return 1
  sleep 0.25

  local admitted=0
  grep -q "CloudIST - Connected!" "$tmpdir/c62c.out" 2>/dev/null && admitted=$((admitted + 1))
  grep -q "CloudIST - Connected!" "$tmpdir/c62d.out" 2>/dev/null && admitted=$((admitted + 1))
  (( admitted == 1 )) || return 1

  # Liberta a 2.ª vaga -> ambos agora conectados
  printf "Q\n" >&4
  exec 4>&-
  wait "$pB" || return 1
  wait_pattern "$tmpdir/c62c.out" "CloudIST - Connected!" 60 || return 1
  wait_pattern "$tmpdir/c62d.out" "CloudIST - Connected!" 60 || return 1

  printf "Q\n" >&5
  printf "Q\n" >&6
  exec 5>&-
  exec 6>&-
  wait "$pC" "$pD"
}

t63_multiserver_pending_cleanup_on_clean_disconnect() {
  local reg="$tmpdir/r63"
  start_server 2 4 10 4 2 2 "$reg" "$tmpdir/srv63.log" || return 1
  printf "D v63 %s /bin/true 2 1 1\nR r63a v63 2 1 v63 2 2%s\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 631 "$tmpdir/p63a" "$tmpdir/s63a" "$reg" >"$tmpdir/c63a.out" 2>"$tmpdir/c63a.err" &&
  grep -q "Reserved r63a" "$tmpdir/c63a.out" &&
  printf "R r63b v63 2 1 v63 2 2%s\nQ\n" "$TS" |
    timeout 10 ./client/client 632 "$tmpdir/p63b" "$tmpdir/s63b" "$reg" >"$tmpdir/c63b.out" 2>"$tmpdir/c63b.err" &&
  grep -q "Reserved r63b" "$tmpdir/c63b.out"
}

t64_multiserver_pending_cleanup_on_sigkill() {
  local reg="$tmpdir/r64"
  start_server 2 4 10 4 2 1 "$reg" "$tmpdir/srv64.log" || return 1
  cat >"$tmpdir/t64a.conf" <<EOF
D v64 $tmpdir/entradas /bin/true 2 1 1
R r64a v64 2 1 v64 2 2${TS}
E 15000
EOF
  stdbuf -oL ./client/client 641 "$tmpdir/p64a" "$tmpdir/s64a" "$reg" "$tmpdir/t64a.conf" >"$tmpdir/c64a.out" 2>"$tmpdir/c64a.err" &
  local kp=$!
  bg_pids+=("$kp")
  wait_pattern "$tmpdir/c64a.out" "Reserved r64a" 80 || return 1
  kill -9 "$kp"
  wait "$kp" 2>/dev/null || true
  rm -f "$tmpdir/p64a" "$tmpdir/s64a"

  printf "R r64b v64 2 1 v64 2 2%s\nQ\n" "$TS" |
    timeout 10 ./client/client 642 "$tmpdir/p64b" "$tmpdir/s64b" "$reg" >"$tmpdir/c64b.out" 2>"$tmpdir/c64b.err" &&
  grep -q "Reserved r64b" "$tmpdir/c64b.out"
}

t65_observable_lifecycle_reserved_running_gone_from_other_client() {
  local reg="$tmpdir/r65"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv65.log" || return 1
  mkfifo "$tmpdir/c65a.in"
  exec 3<>"$tmpdir/c65a.in"
  stdbuf -oL ./client/client 651 "$tmpdir/p65a" "$tmpdir/s65a" "$reg" <&3 >"$tmpdir/c65a.out" 2>"$tmpdir/c65a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c65a.out" "CloudIST - Connected!" 80 || return 1

  printf "D v65 %s %s 2 1 1\nR r65 v65 1 1%s\n" "$tmpdir/entradas" "$tmpdir/vm_med.sh" "$TS" >&3
  wait_pattern "$tmpdir/c65a.out" "Reserved r65" 80 || return 1

  # 1) Observador vê RESERVED
  printf "L\nQ\n" | timeout 10 ./client/client 652 "$tmpdir/p65b1" "$tmpdir/s65b1" "$reg" >"$tmpdir/c65b1.out" 2>&1 || return 1
  grep -q "r65_1 .*State: RESERVED" "$tmpdir/c65b1.out" || return 1

  # 2) A executa -> Observador vê RUNNING
  printf "A r65\n" >&3
  wait_pattern "$tmpdir/c65a.out" "Running reservation r65" 80 || return 1
  printf "L\nQ\n" | timeout 10 ./client/client 653 "$tmpdir/p65b2" "$tmpdir/s65b2" "$reg" >"$tmpdir/c65b2.out" 2>&1 || return 1
  grep -q "r65_1 .*State: RUNNING" "$tmpdir/c65b2.out" || return 1

  printf "Q\n" >&3
  exec 3>&-
  wait "$pA"

  # 3) Após VM terminar -> Observador vê lista vazia
  sleep 1.4
  printf "L\nQ\n" | timeout 10 ./client/client 654 "$tmpdir/p65b3" "$tmpdir/s65b3" "$reg" >"$tmpdir/c65b3.out" 2>&1 &&
  ! grep -q "r65_1" "$tmpdir/c65b3.out"
}

t66_shared_vmtypes_cascade_across_3_clients() {
  local reg="$tmpdir/r66"
  start_server 1 8 16 4 2 2 "$reg" "$tmpdir/srv66.log" || return 1
  printf "D vta66 %s /bin/true 1 1 1\nQ\n" "$tmpdir/entradas" |
    timeout 10 ./client/client 661 "$tmpdir/p66a" "$tmpdir/s66a" "$reg" >/dev/null 2>&1 || return 1
  printf "D vtb66 %s /bin/true 2 1 1\nR r66b vta66 1 1%s\nA r66b\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 662 "$tmpdir/p66b" "$tmpdir/s66b" "$reg" >"$tmpdir/c66b.out" 2>&1 || return 1
  grep -q "Running reservation r66b" "$tmpdir/c66b.out" || return 1
  printf "R r66c vta66 1 1 vtb66 1 1%s\nL\nA r66c\nQ\n" "$TS" |
    timeout 10 ./client/client 663 "$tmpdir/p66c" "$tmpdir/s66c" "$reg" >"$tmpdir/c66c.out" 2>&1 &&
  grep -q "VM Type: vta66" "$tmpdir/c66c.out" &&
  grep -q "VM Type: vtb66" "$tmpdir/c66c.out" &&
  grep -q "Running reservation r66c" "$tmpdir/c66c.out"
}

t67_server_restart_same_register_fifo() {
  local reg="$tmpdir/r67"
  start_server 1 4 10 2 2 2 "$reg" "$tmpdir/srv67a.log" || return 1
  printf "D old_vt %s /bin/true 1 1 1\nQ\n" "$tmpdir/entradas" |
    timeout 10 ./client/client 671 "$tmpdir/p67a" "$tmpdir/s67a" "$reg" >"$tmpdir/c67a.out" 2>&1 || return 1
  grep -q "RAM / Server  : 4" "$tmpdir/c67a.out" || return 1
  stop_server

  # Reinicia no MESMO FIFO com novas especificações
  start_server 2 8 20 4 2 2 "$reg" "$tmpdir/srv67b.log" || return 1
  printf "R r_old old_vt 1 1%s\nQ\n" "$TS" |
    timeout 10 ./client/client 672 "$tmpdir/p67b" "$tmpdir/s67b" "$reg" >"$tmpdir/c67b.out" 2>"$tmpdir/c67b.err" &&
  grep -q "Servers       : 2" "$tmpdir/c67b.out" &&
  grep -q "RAM / Server  : 8" "$tmpdir/c67b.out" &&
  grep -q "Error making reservation r_old" "$tmpdir/c67b.err"
}

t68_client_wait_does_not_block_other_client_ops() {
  local reg="$tmpdir/r68"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv68.log" || return 1
  echo "E 1500" >"$tmpdir/t68a.conf"
  stdbuf -oL ./client/client 681 "$tmpdir/p68a" "$tmpdir/s68a" "$reg" "$tmpdir/t68a.conf" >"$tmpdir/c68a.out" 2>"$tmpdir/c68a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c68a.out" "Waiting" 80 || return 1

  local t0 dt
  t0=$(now_ms)
  printf "D v68 %s /bin/true 2 1 1\nR r68 v68 1 1%s\nA r68\nL\nQ\n" "$tmpdir/entradas" "$TS" |
    timeout 10 ./client/client 682 "$tmpdir/p68b" "$tmpdir/s68b" "$reg" >"$tmpdir/c68b.out" 2>"$tmpdir/c68b.err" || return 1
  dt=$(( $(now_ms) - t0 ))

  kill -0 "$pA" 2>/dev/null || return 1
  wait "$pA" || return 1
  (( dt < 700 )) && grep -q "Running reservation r68" "$tmpdir/c68b.out"
}

t69_20_concurrent_vms_on_single_server() {
  local reg="$tmpdir/r69"
  start_server 1 20 20 20 4 4 "$reg" "$tmpdir/srv69.log" || return 1
  printf "D v69 %s %s 1 1 1\nQ\n" "$tmpdir/entradas" "$tmpdir/vm_fast.sh" |
    timeout 10 ./client/client 690 "$tmpdir/p690" "$tmpdir/s690" "$reg" >/dev/null 2>&1 || return 1

  local pids=()
  for i in 1 2 3 4; do
    printf "R r69_%d v69 5 1%s\nA r69_%d\n" "$i" "$TS" "$i" >"$tmpdir/t69_${i}.conf"
    timeout 15 ./client/client "$((690+i))" "$tmpdir/p69_${i}" "$tmpdir/s69_${i}" "$reg" "$tmpdir/t69_${i}.conf" \
      >"$tmpdir/c69_${i}.out" 2>"$tmpdir/c69_${i}.err" &
    pids+=("$!")
  done
  for p in "${pids[@]}"; do wait "$p" || return 1; done

  sleep 1.3
  printf "R r69_all v69 20 1%s\nL\nQ\n" "$TS" |
    timeout 10 ./client/client 699 "$tmpdir/p699" "$tmpdir/s699" "$reg" >"$tmpdir/c699.out" 2>"$tmpdir/c699.err" &&
  grep -q "Reserved r69_all" "$tmpdir/c699.out" &&
  (( $(grep -c "State: RESERVED" "$tmpdir/c699.out") == 20 ))
}

t70_empty_comments_only_conf_file() {
  local reg="$tmpdir/r70"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv70.log" || return 1
  cat >"$tmpdir/t70.conf" <<'EOF'
# apenas comentarios

# sem comandos ativos
EOF
  timeout 10 ./client/client 700 "$tmpdir/p70" "$tmpdir/s70" "$reg" "$tmpdir/t70.conf" >"$tmpdir/c70.out" 2>"$tmpdir/c70.err" &&
  grep -q "CloudIST - Connected!" "$tmpdir/c70.out" &&
  [[ ! -e "$tmpdir/p70" && ! -e "$tmpdir/s70" ]]
}

t71_vm_creates_nested_output_dir_cleaned_on_exit() {
  local reg="$tmpdir/r71"
  cat >"$tmpdir/vm_mkout.sh" <<'EOF'
#!/bin/sh
mkdir -p out/lvl1/lvl2
echo "temp" > out/lvl1/lvl2/artifact.txt
EOF
  chmod +x "$tmpdir/vm_mkout.sh"

  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv71.log" || return 1
  printf "D v71 %s %s 1 1 1\nR r71_clean v71 2 1%s\nA r71_clean\nE 1300\nQ\n" \
    "$tmpdir/entradas" "$tmpdir/vm_mkout.sh" "$TS" |
    timeout 10 ./client/client 710 "$tmpdir/p71" "$tmpdir/s71" "$reg" >"$tmpdir/c71.out" 2>"$tmpdir/c71.err" &&
  grep -q "Running reservation r71_clean" "$tmpdir/c71.out" &&
  [[ ! -d /tmp/CloudIST/r71_clean ]]
}

t72_failed_reserve_does_not_consume_session_reservation_slot() {
  local reg="$tmpdir/r72"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv72.log" || return 1
  cat >"$tmpdir/t72.conf" <<EOF
D v72 $tmpdir/entradas /bin/true 2 1 1
R r72_fail v72 3 1${TS}
R r72_ok v72 2 1${TS}
L
EOF
  timeout 10 ./client/client 720 "$tmpdir/p72" "$tmpdir/s72" "$reg" "$tmpdir/t72.conf" >"$tmpdir/c72.out" 2>"$tmpdir/c72.err" &&
  grep -q "Error making reservation r72_fail" "$tmpdir/c72.err" &&
  grep -q "Reserved r72_ok" "$tmpdir/c72.out" &&
  (( $(grep -c "State: RESERVED" "$tmpdir/c72.out") == 2 ))
}

# ==============================================================================
# GRUPO G (Extra Ex. 2) — Mais 4 testes de sinais e timeouts (--ex2: T73..T76)
# ==============================================================================

t73_ex2_sigusr1_on_running_client_preserves_running_vm() {
  local reg="$tmpdir/r73"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv73.log" || return 1
  cat >"$tmpdir/t73a.conf" <<EOF
D v73 $tmpdir/entradas $tmpdir/vm_slow.sh 2 1 1
R r73 v73 1 1 60
A r73
E 15000
EOF
  stdbuf -oL ./client/client 731 "$tmpdir/p73a" "$tmpdir/s73a" "$reg" "$tmpdir/t73a.conf" >"$tmpdir/c73a.out" 2>"$tmpdir/c73a.err" &
  local pA=$!
  bg_pids+=("$pA")
  wait_pattern "$tmpdir/c73a.out" "Waiting" 80 || return 1
  kill -USR1 "$pA"
  wait "$pA" 2>/dev/null || true
  [[ -s "$tmpdir/c73a.err" ]] || return 1

  printf "L\nQ\n" | timeout 10 ./client/client 732 "$tmpdir/p73b" "$tmpdir/s73b" "$reg" >"$tmpdir/c73b.out" 2>&1 &&
  grep -q "r73_1 .*State: RUNNING" "$tmpdir/c73b.out"
}

t74_ex2_timeout_kills_all_3_vms_in_reservation() {
  local reg="$tmpdir/r74"
  start_server 1 8 16 4 2 2 "$reg" "$tmpdir/srv74.log" || return 1
  cat >"$tmpdir/t74.conf" <<EOF
D v74 $tmpdir/entradas $tmpdir/vm_sleep15.sh 2 1 1
R r74 v74 3 1 2
A r74
E 10000
EOF
  timeout 12 ./client/client 741 "$tmpdir/p74a" "$tmpdir/s74a" "$reg" "$tmpdir/t74.conf" >"$tmpdir/c74a.out" 2>"$tmpdir/c74a.err" || true
  [[ -s "$tmpdir/c74a.err" ]] || return 1
  sleep 0.5
  printf "L\nQ\n" | timeout 10 ./client/client 742 "$tmpdir/p74b" "$tmpdir/s74b" "$reg" >"$tmpdir/c74b.out" 2>&1 &&
  ! grep -q "r74_" "$tmpdir/c74b.out"
}

t75_ex2_two_clients_different_timeouts_2s_vs_6s() {
  local reg="$tmpdir/r75"
  start_server 1 8 16 4 2 2 "$reg" "$tmpdir/srv75.log" || return 1
  printf "D v_sl %s %s 2 1 1\nD v_fs %s %s 2 1 1\nQ\n" \
    "$tmpdir/entradas" "$tmpdir/vm_sleep15.sh" "$tmpdir/entradas" "$tmpdir/vm_fast.sh" |
    timeout 10 ./client/client 750 "$tmpdir/p750" "$tmpdir/s750" "$reg" >/dev/null 2>&1 || return 1

  printf "R r75a v_sl 1 1 2\nA r75a\nE 10000\n" >"$tmpdir/t75a.conf"
  printf "R r75b v_fs 1 1 6\nA r75b\nE 1200\n" >"$tmpdir/t75b.conf"

  timeout 12 ./client/client 751 "$tmpdir/p75a" "$tmpdir/s75a" "$reg" "$tmpdir/t75a.conf" >"$tmpdir/c75a.out" 2>"$tmpdir/c75a.err" &
  local pA=$!
  timeout 12 ./client/client 752 "$tmpdir/p75b" "$tmpdir/s75b" "$reg" "$tmpdir/t75b.conf" >"$tmpdir/c75b.out" 2>"$tmpdir/c75b.err" &
  local pB=$!
  wait "$pA" 2>/dev/null || true
  wait "$pB" || return 1

  [[ -s "$tmpdir/c75a.err" ]] && [[ ! -s "$tmpdir/c75b.err" ]]
}

t76_ex2_ram_recovered_after_server_timeout() {
  local reg="$tmpdir/r76"
  start_server 1 4 10 4 2 2 "$reg" "$tmpdir/srv76.log" || return 1
  cat >"$tmpdir/t76a.conf" <<EOF
D v76 $tmpdir/entradas $tmpdir/vm_sleep15.sh 4 1 1
R r76a v76 1 1 2
A r76a
E 10000
EOF
  timeout 12 ./client/client 761 "$tmpdir/p76a" "$tmpdir/s76a" "$reg" "$tmpdir/t76a.conf" >"$tmpdir/c76a.out" 2>"$tmpdir/c76a.err" || true
  [[ -s "$tmpdir/c76a.err" ]] || return 1
  sleep 0.6
  printf "R r76b v76 1 1 60\nQ\n" |
    timeout 10 ./client/client 762 "$tmpdir/p76b" "$tmpdir/s76b" "$reg" >"$tmpdir/c76b.out" 2>"$tmpdir/c76b.err" &&
  grep -q "Reserved r76b" "$tmpdir/c76b.out"
}

# ==============================================================================
# Execução da Suite
# ==============================================================================
suite_start=$(now_ms)

mode_label="Exercicio 1 (66 testes: T01..T50, T57..T72)"
if (( GUIDE_ONLY == 1 && RUN_EX2 == 1 )); then
  mode_label="Guiao Oficial (Ex. 1 + Ex. 2)"
elif (( GUIDE_ONLY == 1 )); then
  mode_label="Guiao Oficial (Ex. 1: T19, T20, T21, T39)"
elif (( RUN_EX2 == 1 )); then
  mode_label="Exercicio 1 + Exercicio 2 (76 testes: T01..T76)"
fi
if [[ -n "$ONLY_TEST" ]]; then
  mode_label="Filtro unico: ${ONLY_TEST}"
fi

printf "\n%s╔════════════════════════════════════════════════════════════════════════╗%s\n" "$C_BCYAN" "$C_RESET"
printf "%s║%s  %s%-68s%s  %s║%s\n" "$C_BCYAN" "$C_RESET" "$C_BWHITE" "CloudIST - Suite de Testes Parte 2" "$C_RESET" "$C_BCYAN" "$C_RESET"
printf "%s║%s  %sModo:%s %-62s  %s║%s\n" "$C_BCYAN" "$C_RESET" "$C_DIM" "$C_RESET" "$mode_label" "$C_BCYAN" "$C_RESET"
printf "%s╚════════════════════════════════════════════════════════════════════════╝%s\n" "$C_BCYAN" "$C_RESET"

print_group "Grupo A: Argumentos e Limites de Arranque (T01..T08)"
run_test T01 "cloudIST rejeita argc inválido" t01_server_bad_argc
run_test T02 "cloudIST rejeita valores 0 inválidos" t02_server_bad_values
run_test T03 "client rejeita argc inválido" t03_client_bad_argc
run_test T04 "client rejeita client_id inválido" t04_client_bad_id
run_test T05 "client rejeita .conf inválido/inexistente" t05_client_bad_conf
run_test T06 "client falha limpo sem servidor e apaga FIFOs" t06_client_no_server_fifo
run_test T07 "client aceita FIFO path no limite exato (39 chars)" t07_client_fifo_path_39_chars
run_test T08 "client rejeita FIFO path acima do limite (40 chars)" t08_client_fifo_path_40_chars_rejected

print_group "Grupo B: Ligação, Specs e DEFINE (T09..T18)"
run_test T09 "CONNECT devolve specs exatas (CPU fracionário 2.50)" t09_connect_fractional_specs
run_test T10 "CONNECT substitui FIFOs stale pré-existentes" t10_connect_overwrites_stale_fifos
run_test T11 "DEFINE rejeita executável inexistente" t11_define_bad_exec
run_test T12 "DEFINE rejeita diretoria de inputs inexistente" t12_define_bad_input_dir
run_test T13 "DEFINE rejeita exec_path que é diretoria" t13_define_exec_is_directory
run_test T14 "DEFINE rejeita input_folder que é ficheiro" t14_define_input_is_file
run_test T15 "DEFINE rejeita duplicado (mesmo cliente e entre clientes)" t15_define_duplicate_same_and_cross_client
run_test T16 "DEFINE com caminhos relativos e CPU 0.25 executa" t16_define_relative_paths_and_fractional_cpu
run_test T17 "DEFINE/RESERVE/RUN/LIST com IDs no limite (39 chars)" t17_define_and_reserve_max_39char_ids
run_test T18 "DEFINE no limite MAX_VM_TYPES=128 (129.º falha)" t18_define_max_vm_types_128_boundary

print_group "Grupo C: RESERVE — Fronteiras, Multi-Servidor e Atomicidade (T19..T29)"
run_test T19 "RESERVE fronteiras de RAM (2/4, 4/4, 6/4)" t19_reserve_ram_boundaries
run_test T20 "RESERVE fronteiras de Disk (4/4, 6/4)" t20_reserve_disk_boundaries
run_test T21 "RESERVE fronteiras de CPU fracionário (4x0.25 vs 5x0.25)" t21_reserve_fractional_cpu_boundaries
run_test T22 "RESERVE rejeita amount=0" t22_reserve_zero_amount
run_test T23 "RESERVE rejeita server_id=0 e server_id>N" t23_reserve_invalid_server_ids
run_test T24 "RESERVE rejeita VMType inexistente" t24_reserve_unknown_vmtype
run_test T25 "RESERVE multi-item no mesmo servidor soma recursos" t25_reserve_multi_item_same_server_sum
run_test T26 "RESERVE multi-servidor (4 servidores numa só linha)" t26_reserve_four_servers_distribution
run_test T27 "RESERVE rollback atómico em falha parcial multi-servidor" t27_reserve_multiserver_atomic_rollback
run_test T28 "Máximo 1 reserva por sessão (PENDING, RUNNING e FINISHED)" t28_one_reservation_per_session_after_run_and_finish
run_test T29 "RESERVE limites MAX_RESERVATIONS_ITEMS=32 e MAX_VMS=128" t29_reserve_max_items_32_and_max_vms_128

print_group "Grupo D: RUN (A), Isolamento, Erros e LIST (T30..T37)"
run_test T30 "Erros consecutivos em A não desalinham o pipe" t30_run_error_paths_keep_pipe_aligned
run_test T31 "Isolamento de inputs aninhados entre 3 VMs do mesmo tipo" t31_vm_nested_input_isolation
run_test T32 "VM com exit 42 é recolhida e liberta recursos" t32_vm_nonzero_exit_still_reaped_and_freed
run_test T33 "LIST em datacenter vazio" t33_list_empty_datacenter
run_test T34 "LIST cruza VMs RESERVED e RUNNING de vários clientes" t34_list_cross_client_mixed_reserved_and_running
run_test T35 "DISCONNECT limpo: limpa PENDING, preserva RUNNING" t35_clean_disconnect_pending_vs_running
run_test T36 "Parser: comentários #, linhas vazias, H, E 0, erros e EOF" t36_parser_comments_blank_help_invalid_eof
run_test T37 "Reutilização de reservation_id após cleanup e término" t37_reuse_reservation_id_after_cleanup_and_finish

print_group "Grupo E: Concorrência, Pool max_clients, Races e Falhas (T38..T45)"
run_test T38 "max_clients=1 serializa 4 clientes concorrentes" t38_max_clients_1_serializes_4_clients
run_test T39 "max_clients=2 (Guião §2): L concorrente + bloqueio do 3.º" t39_guide_test2_concurrent_l_and_third_client_blocking
run_test T40 "Race DEFINE concorrente (8 clientes, exatamente 1 vence)" t40_concurrent_define_race_exact_one_winner
run_test T41 "Contenção de RAM: 6 clientes a disputar 1 servidor 4 GB" t41_resource_contention_6_clients_on_4gb_server
run_test T42 "kill -9 com PENDING liberta vaga e RAM imediatamente" t42_sigkill_pending_frees_slot_and_ram
run_test T43 "kill -TERM com PENDING liberta vaga e RAM imediatamente" t43_sigterm_pending_frees_slot_and_ram
run_test T44 "kill -9 com RUNNING preserva VM até à conclusão" t44_sigkill_running_vm_survives_to_completion
run_test T45 "Limpeza seletiva PENDING vs RUNNING no mesmo client_id" t45_selective_cleanup_same_client_id_pending_and_running

print_group "Grupo F: Stress Pesado, Caos e Integridade do Servidor (T46..T50)"
run_test T46 "Rajada de 25 ligações/desligações rápidas (churn FIFOs)" t46_rapid_connect_disconnect_churn_25
run_test T47 "Tempestade de 50 LIST concorrentes durante churn de VMs" t47_concurrent_list_storm_during_vm_churn
run_test T48 "Caos: 10 clientes (max_clients=3), 4 mortos com kill -9" t48_chaos_10_clients_4_killed_midflight
run_test T49 "Stress pesado: 30 clientes concorrentes (max_clients=5, 4 srv)" t49_heavy_stress_30_clients_max5
run_test T50 "Auditoria de FD leaks (/proc/pid/fd) e zombies após 20 sessões" t50_server_fd_leak_and_zombie_check

print_group "Grupo H: Cenários Adicionais Estilo Guião Oficial (T57..T72)"
run_test T57 "Fronteira dupla simultânea de RAM e Disk (4 GB / 4 GB)" t57_dual_boundary_ram_and_disk
run_test T58 "Fronteira de CPU decimal exata (8x0.125 vs 9x0.125)" t58_exact_binary_fraction_cpu_0125
run_test T59 "Servidor 1 cheio não bloqueia reservas no Servidor 2" t59_server1_full_does_not_block_server2
run_test T60 "Guião §2 variante: D+R+L completos no C11 durante espera do C12" t60_guide2_variant_full_d_r_l_during_wait
run_test T61 "Guião §2 variante: C11 sai cedo e admite C13 enquanto C12 espera" t61_guide2_variant_first_client_frees_slot_early
run_test T62 "Guião §2 variante: 2 vagas + 2 clientes em espera admitidos 1 a 1" t62_guide2_variant_two_waiters_admitted_one_by_one
run_test T63 "Recuperação multi-servidor após Q com reserva PENDING" t63_multiserver_pending_cleanup_on_clean_disconnect
run_test T64 "Recuperação multi-servidor após kill -9 com reserva PENDING" t64_multiserver_pending_cleanup_on_sigkill
run_test T65 "Ciclo observável por 3.º cliente: RESERVED -> RUNNING -> vazio" t65_observable_lifecycle_reserved_running_gone_from_other_client
run_test T66 "Partilha de múltiplos VMTypes em cascata entre 3 clientes" t66_shared_vmtypes_cascade_across_3_clients
run_test T67 "Reinício do servidor no mesmo FIFO com specs e estado novos" t67_server_restart_same_register_fifo
run_test T68 "Espera E longa num cliente não atrasa D/R/A/L de outro cliente" t68_client_wait_does_not_block_other_client_ops
run_test T69 "20 VMs concorrentes num único servidor + recuperação total" t69_20_concurrent_vms_on_single_server
run_test T70 "Ficheiro .conf só com comentários e linhas vazias (sessão vazia)" t70_empty_comments_only_conf_file
run_test T71 "VM cria subpastas de output e servidor limpa recursivamente" t71_vm_creates_nested_output_dir_cleaned_on_exit
run_test T72 "Reserva falhada não gasta o limite de 1 reserva por sessão" t72_failed_reserve_does_not_consume_session_reservation_slot

if (( RUN_EX2 == 1 )); then
  print_group "Grupo G: Exercício 2 — SIGUSR1 e Timeouts (T51..T56, T73..T76)"
  run_test T51 "Ex2: SIGUSR1 em cliente interativo (PENDING) liberta RAM" t51_ex2_sigusr1_idle_pending_frees_ram
  run_test T52 "Ex2: SIGUSR1 interrompe espera E 15000 imediatamente" t52_ex2_sigusr1_interrupts_wait_15s
  run_test T53 "Ex2: Timeout real do servidor (SIGTERM + SIGUSR1)" t53_ex2_server_timeout_sigterm
  run_test T54 "Ex2: Timeout real em VM teimosa (SIGTERM -> 2s -> SIGKILL)" t54_ex2_server_timeout_sigkill_after_2s_grace
  run_test T55 "Ex2: VM que termina antes do timeout não recebe SIGUSR1" t55_ex2_vm_finishes_before_timeout_no_signal
  run_test T56 "Ex2: Isolamento de SIGUSR1 entre 2 clientes simultâneos" t56_ex2_sigusr1_isolation_between_two_clients
  run_test T73 "Ex2: SIGUSR1 em cliente com VM RUNNING preserva a VM" t73_ex2_sigusr1_on_running_client_preserves_running_vm
  run_test T74 "Ex2: Timeout mata todas as 3 VMs da reserva" t74_ex2_timeout_kills_all_3_vms_in_reservation
  run_test T75 "Ex2: 2 clientes com timeouts diferentes (2s expira, 6s passa)" t75_ex2_two_clients_different_timeouts_2s_vs_6s
  run_test T76 "Ex2: Recuperação total de RAM após timeout real do servidor" t76_ex2_ram_recovered_after_server_timeout
fi

suite_elapsed=$(( $(now_ms) - suite_start ))
total_run=$(( PASS_COUNT + FAIL_COUNT ))
border_color="$C_BGREEN"
status_word="TODOS OS TESTES PASSARAM"
if (( FAIL_COUNT > 0 )); then
  border_color="$C_BRED"
  status_word="FORAM DETETADAS FALHAS"
fi

printf "\n%s╔════════════════════════════════════════════════════════════════════════╗%s\n" "$border_color" "$C_RESET"
printf "%s║%s  %s%-68s%s  %s║%s\n" "$border_color" "$C_RESET" "$border_color" "$status_word" "$C_RESET" "$border_color" "$C_RESET"
printf "%s║%s  %s✓ PASS: %-4d%s  |  %s✗ FAIL: %-4d%s  |  Total: %-4d  |  Tempo: %6dms     %s║%s\n" \
  "$border_color" "$C_RESET" "$C_BGREEN" "$PASS_COUNT" "$C_RESET" "$C_BRED" "$FAIL_COUNT" "$C_RESET" "$total_run" "$suite_elapsed" "$border_color" "$C_RESET"
printf "%s╚════════════════════════════════════════════════════════════════════════╝%s\n" "$border_color" "$C_RESET"

if (( FAIL_COUNT > 0 )); then
  printf "\n%sTestes que falharam:%s\n" "$C_BRED" "$C_RESET" >&2
  for item in "${FAILED_LIST[@]}"; do
    printf "  %s✗%s %s\n" "$C_BRED" "$C_RESET" "$item" >&2
  done
  exit 1
fi
if (( RUN_EX2 == 0 )); then
  printf "%s[INFO]%s Testes Ex. 2 (T51..T56, T73..T76) ignorados. Use %s--ex2%s quando implementares o Ex. 2.\n" \
    "$C_BYELLOW" "$C_RESET" "$C_BOLD" "$C_RESET"
fi
