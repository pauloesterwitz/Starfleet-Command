#!/bin/bash
# run-sglang-dp2.sh: the same model as ONE full copy per Spark (data parallel 2) behind sgl-router,
# so two Sparks serve twice the requests instead of splitting one (TP=2). Called by serve-sglang.sh
# for *-dp2 keys with the same exports as run-sglang-single.sh.
#   worker Jean-Luc 127.0.0.1:31001   worker Kathryn 127.0.0.1:31002 (ssh -L tunnel)
#   router 127.0.0.1:31000, route-key-proxy 127.0.0.1:$PORT (what llama-swap proxies to)
# Routing (Paul 2026-12-04): a running conversation NEVER changes Spark; only NEW conversations go
# to the less busy one. route-key-proxy.py (on $PORT, what llama-swap proxies to) stamps each request
# with x-sgl-routing-key = sha1(system prompt + first user message); sgl-router --policy sticky pins
# each key to its Spark for 24 h of idle time, and sends unseen keys to the less loaded worker.
# Knob: NEW_CONV_POLICY=load_based|power_of_two|round_robin (how NEW conversations are placed).
set -uo pipefail
LS=$HOME/llama-swap; PORT="${PORT:-8100}"; NAME=sglang-dp2
R=sglang-dp2-router; PR=31000; P1=31001; P2=31002
if [ "${1:-}" = down ]; then
  pkill -f "route-key-proxy.py [0-9]+ 31000" 2>/dev/null; docker rm -f $R $NAME >/dev/null 2>&1; ssh -o BatchMode=yes -o ConnectTimeout=10 10.100.0.1 "docker rm -f $NAME" >/dev/null 2>&1
  exit 0
fi
[ "${DRYRUN:-0}" = 1 ] && { echo "dp2: jl:$P1 kathryn:$P2 router:$PR (sticky, new=${NEW_CONV_POLICY:-load_based}) proxy:$PORT"; exit 0; }

pids=()
cleanup(){ docker rm -f $R >/dev/null 2>&1; kill "${pids[@]}" 2>/dev/null; "$0" down; }
trap cleanup EXIT INT TERM HUP
CTR_NAME=$NAME FORCE_NODE=jl      PORT=$P1 "$LS/run-sglang-single.sh" & pids+=($!)
CTR_NAME=$NAME FORCE_NODE=kathryn PORT=$P2 "$LS/run-sglang-single.sh" & pids+=($!)

# Both engines must be healthy before the router starts, so llama-swap's /health on the router
# means "both Sparks serve". One worker dying during load fails the whole member (no half state).
until curl -sf localhost:$P1/health >/dev/null && curl -sf localhost:$P2/health >/dev/null; do
  for p in "${pids[@]}"; do kill -0 "$p" 2>/dev/null || { echo "run-sglang-dp2: a worker exited during load" >&2; exit 1; }; done
  sleep 5
done
echo "run-sglang-dp2: both workers healthy, starting router :$PR and route-key proxy :$PORT" >&2
docker run --rm --name $R --network host --entrypoint /opt/sglang/bin/sgl-router "$IMAGE" \
  --model-id "$SERVED_NAME" --no-tokenizer --host 127.0.0.1 --port $PR \
  --policy sticky --sticky-fallback-policy "${NEW_CONV_POLICY:-load_based}" --sticky-idle-secs 86400 \
  --worker-urls http://127.0.0.1:$P1 http://127.0.0.1:$P2 --request-timeout-secs 2400 &
pids+=($!)
until curl -sf localhost:$PR/health >/dev/null; do sleep 1; done
python3 "$LS/route-key-proxy.py" "$PORT" $PR &
pids+=($!)
wait -n "${pids[@]}"   # any worker, the router or the proxy dying takes the member down; trap cleans up
