#!/usr/bin/env python3
"""
Auto Launcher diagnostics receiver. Python standard library only; runs behind Caddy (HTTPS).

  POST /api/ingest     header X-Key: <INGEST_KEY>     {"device": "...", "events": ["..."], "snapshot": "..."}
  GET  /api/events     header Authorization: Bearer <READ_TOKEN>   ?since=<ms>&limit=<n>   -> JSON lines
  GET  /api/snapshot   header Authorization: Bearer <READ_TOKEN>   -> latest full report
  GET  /api/health     -> ok

Config from the environment: INGEST_KEY, READ_TOKEN, DATA_DIR (default /var/lib/autolauncher), BIND (127.0.0.1), PORT (8787).
Also answers under /autolauncher/... so it can sit behind an existing site.
"""
import hmac
import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

DATA = os.environ.get("DATA_DIR") or os.environ.get("STATE_DIRECTORY") or "/var/lib/autolauncher"
INGEST_KEY = os.environ["INGEST_KEY"]
READ_TOKEN = os.environ["READ_TOKEN"]
PORT = int(os.environ.get("PORT", "8787"))
EVENTS = os.path.join(DATA, "events.jsonl")
SNAPSHOT = os.path.join(DATA, "snapshot.txt")
MAX_BODY = 2_000_000
MAX_FILE = 20_000_000
lock = threading.Lock()


def same(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode(), b.encode())


class Handler(BaseHTTPRequestHandler):
    server_version = "autolauncher"

    def log_message(self, *args):
        pass

    def send(self, code, body=b"", ctype="text/plain; charset=utf-8"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def reader(self) -> bool:
        return same(self.headers.get("Authorization", ""), "Bearer " + READ_TOKEN)

    def route(self) -> str:
        # Works both at the site root and behind a proxy under /autolauncher/.
        p = urlparse(self.path).path
        return p[len("/autolauncher"):] if p.startswith("/autolauncher/") else p

    def do_GET(self):
        url = urlparse(self.path)
        route = self.route()
        q = parse_qs(url.query)
        if route == "/api/health":
            return self.send(200, b"ok")
        if not self.reader():
            return self.send(401, b"unauthorized")
        if route == "/api/events":
            try:
                since = int(q.get("since", ["0"])[0])
                limit = max(1, min(int(q.get("limit", ["2000"])[0]), 20000))
            except ValueError:
                return self.send(400, b"bad query")
            out = []
            with lock:
                for path in (EVENTS + ".1", EVENTS):
                    if not os.path.exists(path):
                        continue
                    with open(path, encoding="utf-8") as f:
                        for line in f:
                            try:
                                t = json.loads(line)["t"]
                            except (ValueError, KeyError):
                                continue
                            if t > since:
                                out.append(line)
            return self.send(200, "".join(out[-limit:]).encode("utf-8"), "application/x-ndjson; charset=utf-8")
        if route == "/api/snapshot":
            try:
                with open(SNAPSHOT, "rb") as f:
                    return self.send(200, f.read())
            except FileNotFoundError:
                return self.send(404, b"no snapshot yet")
        return self.send(404, b"not found")

    def do_POST(self):
        if self.route() != "/api/ingest":
            return self.send(404, b"not found")
        if not same(self.headers.get("X-Key", ""), INGEST_KEY):
            return self.send(401, b"unauthorized")
        try:
            n = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self.send(400, b"bad length")
        if n <= 0 or n > MAX_BODY:
            return self.send(413, b"too large")
        try:
            body = json.loads(self.rfile.read(n))
        except ValueError:
            return self.send(400, b"bad json")
        now = int(time.time() * 1000)
        device = str(body.get("device", ""))[:80]
        with lock:
            os.makedirs(DATA, exist_ok=True)
            if os.path.exists(EVENTS) and os.path.getsize(EVENTS) > MAX_FILE:
                os.replace(EVENTS, EVENTS + ".1")
            with open(EVENTS, "a", encoding="utf-8") as f:
                for e in (body.get("events") or [])[:5000]:
                    f.write(json.dumps({"t": now, "d": device, "e": str(e)[:4000]}, ensure_ascii=False) + "\n")
                snap = body.get("snapshot")
                if snap:
                    with open(SNAPSHOT, "w", encoding="utf-8") as s:
                        s.write(str(snap))
                    f.write(json.dumps({"t": now, "d": device, "e": "[полный отчёт, %d символов]" % len(str(snap))}, ensure_ascii=False) + "\n")
        return self.send(200, b"ok")


if __name__ == "__main__":
    ThreadingHTTPServer((os.environ.get("BIND", "127.0.0.1"), PORT), Handler).serve_forever()
