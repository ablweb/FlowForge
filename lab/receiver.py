#!/usr/bin/env python3
"""Webhook stub: answers 204 like Discord and appends every delivery to a JSONL log.

usage: receiver.py [port] [logfile]   (defaults: 9000, /out/receiver.jsonl)
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 9000
LOG = sys.argv[2] if len(sys.argv) > 2 else "/out/receiver.jsonl"
KEEP_HEADERS = ("content-type", "user-agent", "x-forgejo-event", "x-gitea-event", "x-forgejo-event-type",
                "x-gitea-event-type", "x-forgejo-delivery", "x-gitea-delivery", "x-github-event")


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("content-length") or 0))
        try:
            body = json.loads(raw or b"null")
        except ValueError:
            body = raw.decode("utf-8", "replace")
        entry = {
            "ts": time.time(),
            "path": self.path,
            "headers": {k: v for k, v in self.headers.items() if k.lower() in KEEP_HEADERS},
            "body": body,
        }
        with open(LOG, "a") as fh:
            fh.write(json.dumps(entry) + "\n")
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok\n")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
