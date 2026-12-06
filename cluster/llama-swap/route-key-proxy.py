#!/usr/bin/env python3
"""route-key-proxy.py <listen_port> <upstream_port>
Sits between llama-swap and sgl-router (--policy sticky) for the DP=2 members. Clients send no
conversation id, so this derives one: sha1(system prompt + FIRST user message). Every later turn of
a conversation repeats both, so it keeps the key and the router keeps it on the same Spark; a new
conversation has a new key and the router's fallback (load_based) sends it to the less busy Spark.
Prefix matching cannot do this: all OpenCode conversations share the same ~10k-token system prompt.
Everything else (paths, headers, SSE streaming) is passed through untouched.
ponytail: stdlib only, HTTP/1.0 close-delimited responses; fine behind llama-swap's reverse proxy."""
import hashlib, http.client, json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UP = int(sys.argv[2]) if len(sys.argv) > 2 else 0
HOP = {"connection", "keep-alive", "transfer-encoding", "content-length", "host"}


def text(c):
    if isinstance(c, str):
        return c
    if isinstance(c, list):  # OpenAI content parts: keep the text, images hash by URL
        return "".join(p.get("text") or str(p.get("image_url", "")) for p in c if isinstance(p, dict))
    return ""


def route_key(body):
    try:
        d = json.loads(body)
    except ValueError:
        return None
    if isinstance(d.get("messages"), list):
        msgs = d["messages"]
        sys_ = "".join(text(m.get("content")) for m in msgs if m.get("role") in ("system", "developer"))
        first = next((text(m.get("content")) for m in msgs if m.get("role") == "user"), "")
        seed = sys_ + "\x00" + first
    elif isinstance(d.get("prompt"), str):
        seed = d["prompt"][:4000]  # raw completions: the opening of the prompt identifies the thread
    else:
        return None
    return hashlib.sha1(seed.encode()).hexdigest()


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def _go(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        hdr = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
        if body and "x-sgl-routing-key" not in {k.lower() for k in hdr}:
            k = route_key(body)
            if k:
                hdr["x-sgl-routing-key"] = k
        c = http.client.HTTPConnection("127.0.0.1", UP, timeout=2400)
        try:
            c.request(self.command, self.path, body or None, hdr)
            r = c.getresponse()
        except OSError as e:
            self.send_error(502, f"router unreachable: {e}")
            return
        self.send_response(r.status, r.reason)
        for k, v in r.getheaders():
            if k.lower() not in HOP:
                self.send_header(k, v)
        self.end_headers()
        while True:
            chunk = r.read1(65536)
            if not chunk:
                break
            self.wfile.write(chunk)
            self.wfile.flush()
        c.close()

    do_GET = do_POST = do_PUT = do_DELETE = _go

    def log_message(self, *a):
        pass


def selftest():
    s = {"role": "system", "content": "You are OpenCode."}
    a1 = json.dumps({"messages": [s, {"role": "user", "content": "fix bug A"}]})
    a3 = json.dumps({"messages": [s, {"role": "user", "content": "fix bug A"},
                                  {"role": "assistant", "content": "done"}, {"role": "user", "content": "now B"}]})
    b1 = json.dumps({"messages": [s, {"role": "user", "content": [{"type": "text", "text": "fix bug C"}]}]})
    assert route_key(a1) == route_key(a3), "same conversation must keep its key"
    assert route_key(a1) != route_key(b1), "new conversation must get a new key"
    assert route_key("not json") is None
    print("selftest ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--selftest"]:
        selftest()
    else:
        ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
