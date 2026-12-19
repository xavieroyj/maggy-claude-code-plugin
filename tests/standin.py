#!/usr/bin/env python3
"""A stand-in for Maggy, for the tests only: a tiny HTTPS (and HTTP) server that answers like Maggy's push API.

  standin.py CERT KEY PORT_FILE   serves HTTPS on a free port (written to PORT_FILE), then HTTP on a second one (PORT_FILE.http)

What it answers is chosen by the post's session_id: "allow" -> 200 with the Allow JSON; "deny" -> the Deny JSON; "timeout" -> 200, empty,
Maggy-Result: timeout; "dismissed" -> 200, empty, Maggy-Result: dismissed; "refuse" -> 403; "slow" -> waits 5 s; anything else -> 200, empty.
It records every request (path, Authorization, body) as a line of JSON in PORT_FILE.log, so the tests can look at what was sent."""
import json
import ssl
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ALLOW = '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}'
DENY = '{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied on Maggy"}}}'
LOG = None


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(n).decode()
        with open(LOG, "a") as f:
            f.write(json.dumps({"path": self.path, "auth": self.headers.get("Authorization"), "type": self.headers.get("Content-Type"), "body": body,
                                "tls": isinstance(self.connection, ssl.SSLSocket)}) + "\n")
        try:
            sid = json.loads(body).get("session_id", "")
        except Exception:
            sid = ""
        status, extra, out = 200, {"Maggy-Result": "ok"}, ""
        if sid == "allow":
            extra, out = {"Maggy-Result": "answered:allow", "Content-Type": "application/json"}, ALLOW
        elif sid == "deny":
            extra, out = {"Maggy-Result": "answered:deny", "Content-Type": "application/json"}, DENY
        elif sid == "timeout":
            extra = {"Maggy-Result": "timeout"}
        elif sid == "dismissed":
            extra = {"Maggy-Result": "dismissed"}
        elif sid == "refuse":
            status, extra = 403, {}
        elif sid == "slow":
            time.sleep(5)
        data = out.encode()
        self.send_response(status)
        for k, v in extra.items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def serve(port_file, tls):
    srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
    if tls:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(sys.argv[1], sys.argv[2])
        srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
    with open(port_file + ".tmp", "w") as f:
        f.write(str(srv.server_address[1]))
    import os
    os.rename(port_file + ".tmp", port_file)
    srv.serve_forever()


if __name__ == "__main__":
    LOG = sys.argv[3] + ".log"
    threading.Thread(target=serve, args=(sys.argv[3] + ".http", False), daemon=True).start()
    serve(sys.argv[3], True)
