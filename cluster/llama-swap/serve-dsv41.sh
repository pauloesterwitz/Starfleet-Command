#!/usr/bin/env bash
# serve-dsv41.sh --port <n>   DeepSeek-V4.1-Flash-1214 (micachi EXL3 2.8bpw) on both Sparks, TensorFold via Mia's kit
# serve-dsv41.sh down         cmdStop: stop both ranks
# Serving settings live in ~/dsv41-1214/scripts/local.sh, except the context window: that is CTX_LEN from ctx-env.sh
# (Fleet's Context selector), default 1M. The engine's assets are compiled per window, so the first load at a new size
# runs the kit's prepare.sh first; each size keeps its own prepared marker. DRYRUN=1 only prints (Fleet probes it).
set -uo pipefail
KIT=$HOME/dsv41-1214
[ "${1:-}" = down ] && exec "$KIT/stop.sh"
PORT=8888; while [ $# -gt 0 ]; do case "$1" in --port) PORT="${2:?port}"; shift 2;; *) shift;; esac; done
if [ "${DRYRUN:-0}" = 1 ]; then
  echo "key=dsv41-1214 sub=DeepSeek-V4.1-Flash-1214-EXL3-2.8bpw served=DeepSeek-V4.1-Flash-1214 need=110000MB ctx=1048576 port=$PORT flags=[--context 1048576]"
  exit 0
fi
STATE=$HOME/.local/state/dsv41-tensorfold
[ -s "$STATE/prepared" ] || { echo "serve-dsv41: not prepared yet, see ~/models/dsv41-1214-prep.log" >&2; exit 1; }
LOG=$HOME/.cache/dsv41-tensorfold/logs/serve.log
exec > >(tee -a "$LOG") 2>&1
echo "==== $(date -Is) start port=$PORT"
CONTEXT=$(( (${CTX_LEN:-1048576} + 8191) / 8192 * 8192 ))
(( CONTEXT > 1048576 )) && CONTEXT=1048576
POOL_TOKENS=$(( CONTEXT * 4 < 1048576 ? CONTEXT * 4 : 1048576 ))   # 4 slots, capped at what fits
MAX_TOKENS=$(( CONTEXT / 2 < 32768 ? CONTEXT / 2 : 32768 ))        # reply length when a request names none
old=$(grep -o 'context=[0-9]*' "$STATE/prepared" | cut -d= -f2)
[ -n "$old" ] && cp "$STATE/prepared" "$STATE/prepared.$old"
[ -s "$STATE/prepared.$CONTEXT" ] && cp "$STATE/prepared.$CONTEXT" "$STATE/prepared"
echo "context $CONTEXT, pool $POOL_TOKENS"
export PORT CONTEXT POOL_TOKENS MAX_TOKENS PREPARE=auto FOREGROUND=1
exec "$KIT/start.sh"
