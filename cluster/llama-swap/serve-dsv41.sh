#!/usr/bin/env bash
# serve-dsv41.sh --port <n>   DeepSeek-V4.1-Flash-1214 (micachi EXL3 2.8bpw) on both Sparks, TensorFold via Mia's kit
# serve-dsv41.sh down         cmdStop: stop both ranks
# All serving settings live in ~/dsv41-1214/scripts/local.sh. Context is fixed at 1M (AOT assets are built for it),
# so a @size from ctxproxy is ignored. DRYRUN=1 only prints (Fleet probes it).
set -uo pipefail
KIT=$HOME/dsv41-1214
[ "${1:-}" = down ] && exec "$KIT/stop.sh"
PORT=8888; while [ $# -gt 0 ]; do case "$1" in --port) PORT="${2:?port}"; shift 2;; *) shift;; esac; done
if [ "${DRYRUN:-0}" = 1 ]; then
  echo "key=dsv41-1214 sub=DeepSeek-V4.1-Flash-1214-EXL3-2.8bpw served=DeepSeek-V4.1-Flash-1214 need=110000MB ctx=1048576 port=$PORT flags=[--context 1048576]"
  exit 0
fi
[ -s "$HOME/.local/state/dsv41-tensorfold/prepared" ] || { echo "serve-dsv41: not prepared yet, see ~/models/dsv41-1214-prep.log" >&2; exit 1; }
LOG=$HOME/.cache/dsv41-tensorfold/logs/serve.log
exec > >(tee -a "$LOG") 2>&1
echo "==== $(date -Is) start port=$PORT"
export PORT PREPARE=0 FOREGROUND=1
exec "$KIT/start.sh"
