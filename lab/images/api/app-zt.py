"""Tiny API for the lab: /health needs no database, /items reads from PostgreSQL.

Configuration comes from environment variables so the same image works in every lab.
"""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pg8000.native

DB_HOST = os.environ.get("DB_HOST", "10.0.3.10")
DB_PORT = int(os.environ.get("DB_PORT", "5432"))
DB_NAME = os.environ.get("DB_NAME", "labdb")
DB_USER = os.environ.get("DB_USER", "labuser")
DB_PASSWORD = os.environ.get("DB_PASSWORD", "labpass")
PORT = int(os.environ.get("PORT", "8080"))


def query(sql):
    """Open a connection, run one query, return the rows."""
    conn = pg8000.native.Connection(
        user=DB_USER,
        password=DB_PASSWORD,
        host=DB_HOST,
        port=DB_PORT,
        database=DB_NAME,
        timeout=3,
    )
    try:
        return conn.run(sql)
    finally:
        conn.close()


class Handler(BaseHTTPRequestHandler):
    def _send(self, status, payload):
        body = json.dumps(payload, default=str).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, {"status": "ok"})
        elif self.path == "/items":
            try:
                rows = query("SELECT id, name, price FROM items ORDER BY id")
                self._send(200, [{"id": r[0], "name": r[1], "price": r[2]} for r in rows])
            except Exception as exc:  # database unreachable, wrong password, ...
                self._send(502, {"error": "database unavailable", "detail": str(exc)})
        elif self.path == "/":
            self._send(200, {"service": "lab-api", "endpoints": ["/health", "/items"]})
        else:
            self._send(404, {"error": "not found"})

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)


if __name__ == "__main__":
    print("lab-api listening on 0.0.0.0:%d, database %s:%d" % (PORT, DB_HOST, DB_PORT), flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
