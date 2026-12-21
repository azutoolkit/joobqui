# Deploy the server

Every deployment comes up the same way: the server starts and needs to know where PostgreSQL and Redis are. What
differs is who answers that question: you on the setup page, or the environment.

```mermaid
flowchart TD
  start(["The server starts"]) --> conn{"Does it know<br/>PostgreSQL and Redis?"}
  conn -- "no" --> page["Serves the setup page<br/>setup code in the log"]
  conn -- "yes: saved, or in the environment" --> run
  page -- "Save and start" --> run["Applies migrations<br/>serves the console"]
```

<p class="diagram-caption">What a starting server decides. With <code>JOOBQUI_SETUP=off</code> it never serves the
setup page: it starts from its environment alone.</p>

## Choose a path

| You want | Use |
|---|---|
| Everything on one host, with PostgreSQL, Redis and HTTPS included | [Docker Compose](./compose.md) |
| The server as one container, with your own PostgreSQL and Redis | [A single container](./container.md) |
| No setup page: images started by a pipeline or an orchestrator | [Unattended install](./unattended.md) |

Then, for all three: [TLS and proxies](./proxy.md) and [First sign-in](./first-steps.md).

## Before you start

- A PostgreSQL database that exists (the server creates the tables) and a Redis 6.2 or newer with persistence. The
  Compose file brings both.
- An address people and workers will use, `https://jobs.example.com`, and something that terminates TLS for it.
- The image, at a tag you chose: `ghcr.io/azutoolkit/joobqui-selfhosted:vX.Y.Z`. `:latest` changes without notice; see
  [Image tags](../upgrading.md#image-tags).

## The setup page

A server with nothing configured serves only a setup page.

1. It prints a one-time setup code in its log ("JoobQ is not set up yet ..."). The code changes on every start until
   setup is finished.
2. Open the server at its HTTPS address and enter the code. The setup page itself is plain HTTP: put a TLS proxy in
   front, or open it only from a trusted network.
3. Enter the public address (`https://...`), Redis and PostgreSQL. **Test connections** checks both.
4. Choose **Save and start**.

The server saves everything encrypted in `/data/joobqui.conf` (its key is `joobqui.key` beside it, or
`JOOBQUI_BOOTSTRAP_KEY`), generates `SESSION_SECRET`, `JOOBQUI_SECRETS_KEY` and `JOOBQUI_PAYLOAD_KEYS` itself, and
restarts into the console.

What the environment already sets is shown as set by the environment and is not asked for: a Redis address
(`REDIS_URL`, `REDIS_HOST`) set there is shown and kept, and the page asks only for the rest. A server whose
environment names PostgreSQL (`DATABASE_URL`) shows no setup page at all; when it was never set up it generates its
secrets at its first start and keeps them in `/data`, as the page would: see [Unattended install](./unattended.md).
`JOOBQUI_SETUP=off` turns the page off in every case; without `DATABASE_URL` the server then stops and says so, since
the accounts live in PostgreSQL.

The server needs no licence key and no account with us, and it makes no outbound call to JoobQ.

## Check it worked

```sh
./joobqui doctor
```

prints `{"status":"ok","database":true,"redis":true,"session":true}` and exits with status 0. Any
`false` exits with status 1: see [The server will not start](../../troubleshooting/server-start.md).
