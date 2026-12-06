#!/bin/bash
# run-sglang-single.sh: SGLang on ONE Spark, the node with the most free memory (pick-node.sh logic).
# Single-node sibling of run-sglang-tp2-cluster.sh, called by serve-sglang.sh for *-single keys with
# IMAGE, MODEL_SUBDIR, SERVED_NAME, MEM_FRACTION, CTX_LEN, MODEL_FLAGS, NEED_MB, PORT exported.
# Kathryn: re-execs itself there with --local behind an ssh -L tunnel (same idiom as serve-kathryn.sh),
# so the container dies with the ssh session when llama-swap stops the member.
# ponytail: one container, no owner labels / reaper; add them if orphans ever show up (cmdStop = down).
set -uo pipefail
LS=$HOME/llama-swap
KATHRYN=10.100.0.1
NAME=${CTR_NAME:-sglang-single}   # run-sglang-dp2.sh uses its own name so it never kills the -fastest-node member
PORT="${PORT:-8100}"
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=4"

if [ "${1:-}" = down ]; then
  docker rm -f $NAME >/dev/null 2>&1; $SSH $KATHRYN "docker rm -f $NAME" >/dev/null 2>&1; exit 0
fi

if [ "${1:-}" != --local ]; then
  jl=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  k=$(timeout 12 $SSH $KATHRYN "awk '/MemAvailable/{print int(\$2/1024)}' /proc/meminfo" 2>/dev/null); k=${k:-0}
  node=jl; [ "$k" -gt "$jl" ] && node=kathryn
  [ -n "${FORCE_NODE:-}" ] && node=$FORCE_NODE
  echo "run-sglang-single: JL=${jl}MB Kathryn=${k}MB need=${NEED_MB}MB -> $node" >&2
  [ "${DRYRUN:-0}" = 1 ] && { echo "$node"; exit 0; }
  if [ "$node" = kathryn ]; then
    q(){ printf '%q' "$1"; }
    exec ssh -tt -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=4 \
      -L "${PORT}:127.0.0.1:${PORT}" $KATHRYN \
      "CTR_NAME=$NAME IMAGE=$(q "$IMAGE") MODEL_SUBDIR=$(q "$MODEL_SUBDIR") SERVED_NAME=$(q "$SERVED_NAME") MEM_FRACTION=$MEM_FRACTION CTX_LEN=$CTX_LEN MODEL_FLAGS=$(q "$MODEL_FLAGS") NEED_MB=$NEED_MB PORT=$PORT SGLANG_ENV=$(q "${SGLANG_ENV:-}") \$HOME/llama-swap/run-sglang-single.sh --local"
  fi
fi

# memcheck refuses (exit != 0) instead of letting the load OOM the node.
"$LS/memcheck.sh" "$NEED_MB" true || exit 1
docker rm -f $NAME >/dev/null 2>&1
trap 'docker stop -t 10 $NAME >/dev/null 2>&1' EXIT INT TERM HUP
read -r -a MFLAGS <<< "$MODEL_FLAGS"
ENVF=(); for kv in ${SGLANG_ENV:-}; do ENVF+=(-e "$kv"); done   # SGLANG_ENV="NAME=val ..." from the arm file (SPEC_ENV)
docker run --rm --name $NAME --network host --runtime=nvidia -e NVIDIA_VISIBLE_DEVICES=all \
  --ipc=host --shm-size=32g --ulimit memlock=-1 -v "$HOME/models":/models:ro \
  -e HF_HUB_OFFLINE=1 -e PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True "${ENVF[@]}" \
  "$IMAGE" python3 -m sglang.launch_server --model-path "/models/$MODEL_SUBDIR" \
  --served-model-name "$SERVED_NAME" --tp-size 1 --mem-fraction-static "$MEM_FRACTION" \
  --context-length "$CTX_LEN" --trust-remote-code --host 127.0.0.1 --port "$PORT" "${MFLAGS[@]}" &
wait $!
