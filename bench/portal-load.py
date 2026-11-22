#!/usr/bin/env python3
"""Load generator for the portal's licence check-in and Stripe webhook paths (#77).

Standard library only. It never creates deployments or touches Stripe: you give it credentials that already exist on the
target (staging or a local control plane) and, for the webhook, a TEST signing secret. Never point it at production with
a live webhook secret.

  portal-load.py heartbeat --base https://staging.example --credentials creds.json --seconds 60 --workers 32
  portal-load.py webhook   --base https://staging.example --secret whsec_test... --seconds 60 --workers 8
  portal-load.py selftest   # checks the generator against a local stub server; says nothing about the portal

creds.json: [{"uuid": "<deployment uuid>", "secret": "<deployment secret>", "origin": "https://its.public.address"}, ...]
Each credential is used by one worker at a time and paced to --per-minute (default 4, under the portal's 60 per minute
per deployment and address limit), so N credentials drive about N * per-minute / 60 requests per second.
"""
import argparse, base64, hashlib, hmac, http.client, json, random, statistics, sys, threading, time, urllib.parse, uuid


def conn(base):
    u = urllib.parse.urlparse(base)
    cls = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
    return cls(u.hostname, u.port or (443 if u.scheme == "https" else 80), timeout=20), u.path.rstrip("/")


class Stats:
    def __init__(self):
        self.lock = threading.Lock()
        self.latencies = []
        self.codes = {}
        self.errors = 0

    def add(self, seconds, code):
        with self.lock:
            self.latencies.append(seconds)
            self.codes[code] = self.codes.get(code, 0) + 1

    def error(self):
        with self.lock:
            self.errors += 1

    def report(self, elapsed):
        lat = sorted(self.latencies)
        n = len(lat)
        pct = lambda p: lat[min(n - 1, int(n * p))] * 1000 if n else float("nan")
        print(json.dumps({
            "requests": n, "errors": self.errors, "seconds": round(elapsed, 1),
            "req_per_s": round(n / elapsed, 1) if elapsed else 0,
            "p50_ms": round(pct(0.50), 1), "p95_ms": round(pct(0.95), 1), "p99_ms": round(pct(0.99), 1),
            "mean_ms": round(statistics.mean(lat) * 1000, 1) if n else None,
            "status_codes": self.codes,
        }, indent=2))


def post(c, prefix, path, headers, body, stats):
    start = time.perf_counter()
    try:
        c.request("POST", prefix + path, body=body, headers=headers)
        r = c.getresponse()
        r.read()
        stats.add(time.perf_counter() - start, r.status)
    except Exception:
        stats.error()
        c.close()


def heartbeat_worker(args, creds, stop, stats):
    c, prefix = conn(args.base)
    interval = 60.0 / args.per_minute
    nexts = {i: time.monotonic() + random.random() * interval for i in range(len(creds))}  # spread the first round
    while not stop.is_set():
        i = min(nexts, key=nexts.get)
        wait = nexts[i] - time.monotonic()
        if wait > 0 and stop.wait(wait):
            break
        cred = creds[i]
        auth = base64.b64encode(f"{cred['uuid']}:{cred['secret']}".encode()).decode()
        body = json.dumps({"origin": cred["origin"], "active_users": random.randint(1, 20), "version": args.version,
                           "instance_id": cred.get("instance_id", cred["uuid"]), "worker_count": random.randint(1, 8)})
        post(c, prefix, "/v1/licensing/heartbeat",
             {"Authorization": "Basic " + auth, "Content-Type": "application/json"}, body, stats)
        nexts[i] += interval


def webhook_worker(args, stop, stats):
    c, prefix = conn(args.base)
    while not stop.is_set():
        event = {"id": "evt_" + uuid.uuid4().hex[:24], "object": "event", "type": args.event_type,
                 "created": int(time.time()), "data": {"object": {"id": "cus_loadtest", "object": "customer"}}}
        body = json.dumps(event)
        stamp = int(time.time())
        sig = hmac.new(args.secret.encode(), f"{stamp}.{body}".encode(), hashlib.sha256).hexdigest()
        post(c, prefix, "/billing/stripe/webhook",
             {"Content-Type": "application/json", "Stripe-Signature": f"t={stamp},v1={sig}"}, body, stats)
        if args.pause:
            stop.wait(args.pause)


def run(args):
    stop, stats, threads = threading.Event(), Stats(), []
    if args.mode == "heartbeat":
        creds = json.load(open(args.credentials))
        groups = [creds[i::args.workers] for i in range(args.workers)]
        for g in (g for g in groups if g):
            threads.append(threading.Thread(target=heartbeat_worker, args=(args, g, stop, stats)))
    else:
        for _ in range(args.workers):
            threads.append(threading.Thread(target=webhook_worker, args=(args, stop, stats)))
    started = time.perf_counter()
    for t in threads:
        t.start()
    time.sleep(args.seconds)
    stop.set()
    for t in threads:
        t.join()
    stats.report(time.perf_counter() - started)


def selftest():
    import http.server, base64 as b64
    seen = {"hb": 0, "wh": 0, "bad": 0}

    class H(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_POST(self):
            body = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode()
            ok = False
            if self.path == "/v1/licensing/heartbeat":
                u, _, s = b64.b64decode(self.headers["Authorization"].split()[1]).decode().partition(":")
                ok = bool(uuid.UUID(u)) and s == "sekret" and "origin" in json.loads(body)
                seen["hb"] += ok
            elif self.path == "/billing/stripe/webhook":
                parts = dict(p.split("=", 1) for p in self.headers["Stripe-Signature"].split(","))
                want = hmac.new(b"whsec_test", f"{parts['t']}.{body}".encode(), hashlib.sha256).hexdigest()
                ok = hmac.compare_digest(parts["v1"], want) and json.loads(body)["id"].startswith("evt_")
                seen["wh"] += ok
            if not ok:
                seen["bad"] += 1
            self.send_response(200 if ok else 401)
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"{}")

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{srv.server_port}"
    creds = [{"uuid": str(uuid.uuid4()), "secret": "sekret", "origin": "https://a.example"} for _ in range(6)]
    json.dump(creds, open("/tmp/portal-load-selftest.json", "w"))
    ns = argparse.Namespace(mode="heartbeat", base=base, credentials="/tmp/portal-load-selftest.json", seconds=3,
                            workers=2, per_minute=600, version="0.7.2")
    run(ns)
    ns = argparse.Namespace(mode="webhook", base=base, secret="whsec_test", seconds=2, workers=2, pause=0.01,
                            event_type="customer.created")
    run(ns)
    srv.shutdown()
    print("stub saw", seen)
    sys.exit(0 if seen["bad"] == 0 and seen["hb"] and seen["wh"] else 1)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="mode", required=True)
    for name in ("heartbeat", "webhook"):
        s = sub.add_parser(name)
        s.add_argument("--base", required=True)
        s.add_argument("--seconds", type=int, default=60)
        s.add_argument("--workers", type=int, default=16)
    sub.choices["heartbeat"].add_argument("--credentials", required=True)
    sub.choices["heartbeat"].add_argument("--per-minute", type=float, default=4)
    sub.choices["heartbeat"].add_argument("--version", default="0.7.2")
    sub.choices["webhook"].add_argument("--secret", required=True, help="a TEST whsec_ secret, never the live one")
    sub.choices["webhook"].add_argument("--event-type", default="customer.created")
    sub.choices["webhook"].add_argument("--pause", type=float, default=0.0)
    sub.add_parser("selftest")
    a = p.parse_args()
    selftest() if a.mode == "selftest" else run(a)
