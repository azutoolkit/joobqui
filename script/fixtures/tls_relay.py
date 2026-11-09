#!/usr/bin/env python3
"""A loopback HTTP relay to the local development server's HTTPS address.

`script/dev-console` serves the self-hosted console over TLS with a certificate from its own local authority. The
polyglot demo runs workers in nine languages, each with its own way of trusting an authority (and Go, .NET and Java
ignore a CA file in the environment on some systems), so `script/polyglot-demo` gives them this relay instead: plain
HTTP on 127.0.0.1, forwarded to the server with the local authority trusted. Local development only: it binds the
loopback address and forwards whatever it is sent, credentials included.

usage: tls_relay.py LISTEN_PORT UPSTREAM_URL CA_FILE
"""
import http.client
import ssl
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOP_BY_HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te", "trailers",
              "transfer-encoding", "upgrade", "host", "content-length"}
# Longer than the server's longest SDK long poll.
UPSTREAM_TIMEOUT = 120


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    port, upstream, ca_file = int(sys.argv[1]), urllib.parse.urlsplit(sys.argv[2]), sys.argv[3]
    if upstream.scheme != "https" or not upstream.hostname:
        raise SystemExit("UPSTREAM_URL must be an https:// address")
    context = ssl.create_default_context(cafile=ca_file)
    local = threading.local()

    def connection(fresh=False):
        if fresh and getattr(local, "connection", None):
            local.connection.close()
            local.connection = None
        if getattr(local, "connection", None) is None:
            local.connection = http.client.HTTPSConnection(upstream.hostname, upstream.port or 443, context=context, timeout=UPSTREAM_TIMEOUT)
        return local.connection

    class Relay(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def relay(self):
            length = int(self.headers.get("Content-Length") or 0)
            body = self.rfile.read(length) if length else None
            headers = {name: value for name, value in self.headers.items() if name.lower() not in HOP_BY_HOP}
            headers["Host"] = upstream.netloc
            response = None
            # A kept-alive upstream connection may have been closed since its last use: one retry on a new one.
            for attempt in (0, 1):
                try:
                    upstream_connection = connection(fresh=attempt == 1)
                    upstream_connection.request(self.command, self.path, body=body, headers=headers)
                    response = upstream_connection.getresponse()
                    payload = response.read()
                    break
                except (OSError, http.client.HTTPException) as error:
                    if attempt == 1:
                        self.send_error(502, f"The development server did not answer: {error.__class__.__name__}")
                        return
            self.send_response(response.status, response.reason)
            for name, value in response.getheaders():
                if name.lower() not in HOP_BY_HOP:
                    self.send_header(name, value)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(payload)

        do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = relay

        def log_message(self, *_args):
            pass

    ThreadingHTTPServer.daemon_threads = True
    try:
        server = ThreadingHTTPServer(("127.0.0.1", port), Relay)
    except OSError as error:
        raise SystemExit(f"Port {port} cannot be used for the relay: {error}")
    print(f"Relaying http://127.0.0.1:{port} to {upstream.geturl()}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
