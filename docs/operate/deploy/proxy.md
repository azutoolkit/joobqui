# TLS and proxies

The server speaks plain HTTP on port 4000. Something in front of it terminates TLS: the Compose file's Caddy, your load
balancer, or an ingress. This page is what that proxy has to do.

```mermaid
flowchart LR
  browser["Browsers<br/>console, live feed"] -- "HTTPS + WebSocket" --> proxy
  workers["Workers and producers"] -- "HTTPS long poll" --> proxy
  prom["Prometheus"] -- "HTTPS /metrics" --> proxy
  proxy["Your TLS proxy<br/>terminates TLS<br/>sets the client address header<br/>checks /readyz"] -- "HTTP :4000" --> s1["Server instance"]
  proxy -- "HTTP :4000" --> s2["Server instance"]
```

<p class="diagram-caption">Everything comes in through one listener. The proxy must be the only way to reach port
4000.</p>

## What to configure

| On the proxy | Why |
|---|---|
| Forward every path to port 4000 | The console (`/ui/`), the API and SDK gateway (`/api/v1`), `/metrics` and the health check share one listener. |
| Check `GET /readyz` | It is public, answers without a session or token, and is `503` until Redis, PostgreSQL and the migrations are ready. |
| Allow WebSocket upgrades | The console's live feed is a WebSocket at `/api/v1/stream`. |
| Allow requests of 10 seconds or longer | SDK workers long-poll for up to 5 seconds. |
| Overwrite one header with the caller's address | See below. |
| No sticky sessions | Sessions are signed cookies; everything shared is in Redis and PostgreSQL. |

The probes need no public exposure: the proxy may restrict `/healthz` and `/readyz` (and `/metrics`) to the internal
network or the load balancer's own checks.

The bundled `Caddyfile.selfhosted` does all of it in ten lines and is a good model for another proxy.

## The client address

Sign-in, sign-up and password reset are rate limited per caller. Behind a proxy every request comes from
the proxy's address, so the server must be told which header carries the real one:

```sh
JOOBQUI_CLIENT_IP_HEADER=X-Real-IP        # Caddy and nginx, when configured to set it
JOOBQUI_CLIENT_IP_HEADER=Fly-Client-IP    # Fly
JOOBQUI_CLIENT_IP_HEADER=CF-Connecting-IP # Cloudflare, and Render, which sits behind it
```

It is also a setting on the console's **Settings** page, and it applies within seconds.

A header holding one address is that address. A list is believed only for `X-Forwarded-For`, where the caller is the entry
`JOOBQUI_TRUSTED_PROXIES` places from the right (default `1`: the proxy appends the address it saw); the first entry is
whatever the caller wrote, so it is never used.

::: warning The proxy must overwrite the header
The server believes whatever the header says. If a caller can reach the server without passing the proxy, or the proxy
passes on a header the caller sent, the caller chooses the address its rate limits count. Make the proxy the only way
in, and make it replace the header on every request.
:::

Without it a production server warns at start and counts every visitor as one client. It does not believe the proxy's
`X-Forwarded-Proto` either, so every worker that joins with a token (**Settings → Workers**) is refused with
`403 https_required`, also when it calls the `https://` address.

With no proxy at all, leave it unset (in the Compose file: `JOOBQUI_CLIENT_IP_HEADER=` in `deploy/.env`).

## The public address

`JOOBQUI_PUBLIC_URL` is the `https://` address people open. The setup page asks for it. Mailed links (password reset,
email confirmation) and the single sign-on redirect are built from it. Change it in **Settings → Connections**; it
applies at the next restart.

## What the server adds itself

Security headers on every answer (a content security policy, and HSTS in production), and the `X-Requested-With`
check on state-changing requests made with a session cookie. The proxy needs to add neither.

## Check it worked

```sh
curl -fsS -o /dev/null -w '%{http_code}\n' https://jobs.example.com/readyz   # 200
curl -fsS https://jobs.example.com/api/v1/capabilities                                     # JSON, no sign-in
```

Then open the console's **Overview** page and enqueue a job: the numbers move without a reload when the WebSocket
gets through the proxy.
