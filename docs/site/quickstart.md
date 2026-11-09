# Quickstart

This runs a licensed self-hosted JoobQUI server with Docker Compose, with its own PostgreSQL and Redis, connects it to
your organization and connects a worker. It uses the deployment bundle of your release: `selfhosted.compose.yml` and
`Caddyfile.selfhosted`, in a `deploy/` folder. Nothing has to be configured by hand: the server asks for what it needs
on a setup page and generates its own secrets.

You need Docker with Compose, a domain name that points at the host (ports 80 and 443 reachable, for the certificate),
and an admin account of an organization with a paid self-hosted licence at [app.joobq.io](https://app.joobq.io/ui/).
There is no licence key to copy: the server fetches its licence when you **Sign in with JoobQ** in step 3.

::: tip Without Compose
`docker run -d -p 4000:4000 -v joobqui-data:/data ghcr.io/azutoolkit/joobqui-selfhosted:latest` starts a server with
nothing configured; its setup page then asks for your own Redis and PostgreSQL. See
[Self-hosted server](/operate/#first-start-the-setup-page).
:::

## 1. Choose the database password

From the folder that holds `deploy/`, write `deploy/.env` with the password of the bundled PostgreSQL and your domain:

```sh
echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)" > deploy/.env
echo "JOOBQUI_SELF_HOSTED_DOMAIN=jobs.example.com" >> deploy/.env
```

The image is `ghcr.io/azutoolkit/joobqui-selfhosted:latest` unless you set `JOOBQUI_SELF_HOSTED_IMAGE` there. `:latest`
follows the newest build, so pin a release tag in production (see [Upgrading](/operate/upgrading#image-tags)). Every other variable is optional: see [Configuration](/reference/configuration).

## 2. Start

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile https up -d
```

This starts PostgreSQL and Redis on a network of their own (not reachable from outside), the server, and Caddy in front
of it with a certificate for your domain from Let's Encrypt (the `https` profile). The server applies its database
migrations itself. Its settings are kept in the `selfhosted_data` volume (`/data`): back it up with the database.

## 3. The setup page and Sign in with JoobQ

Until it is set up the server serves only its setup page. Find the one-time setup code in its log:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env logs app | grep -A4 "not set up yet"
```

Open `https://jobs.example.com/`, enter the code (it changes every time the server starts) and the public address, and
choose **Sign in with JoobQ**. The page shows a short code (also in the log). Choose **Open JoobQ**, sign in at
app.joobq.io as an organization admin, check that the address is your server's and choose **Approve**. Only approve a
code your own server shows you. The server saves its licence in `/data` and the page moves on.

## 4. Connections

The page offers the bundled services: Redis at host `redis`, port `6379`, and PostgreSQL at
`postgres://joobqui@postgres:5432/joobqui`. Type the PostgreSQL password from `deploy/.env` in the password field,
choose **Test connections**, then **Save and start**. The server saves the connections encrypted in `/data`, generates
its secrets (session, secrets key, payload key) and restarts into the console. Then check it:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui doctor
```

No browser near the server? `./joobqui connect --url https://jobs.example.com` connects it from a terminal instead;
for unattended installs see [Licence and Pro key](/operate/licence).

## 5. Sign in

Open `https://jobs.example.com/ui/` and choose **Sign in with JoobQ**: members of your organization sign in with their
JoobQ account, with their portal role (viewer, operator or admin).

Local accounts work beside it. Sign-up is closed by default; the first account made from the command line is an admin:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create admin@example.com admin
```

It asks for the password twice (or reads `JOOBQUI_ACCOUNT_PASSWORD`).

## 6. Connect a worker

SDK workers authenticate with the SDK token. As an admin, open **Settings → Security**, set **SDK gateway token** to a
long random value (`openssl rand -hex 32`, at least 32 characters) and save: it applies within seconds. The `worker`
profile runs an example Python worker with it:

```sh
echo "JOOBQUI_SDK_TOKEN=<the same token>" >> deploy/.env
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile https --profile worker up -d
```

For your own worker, give it `JOOBQ_GATEWAY_URL` (the deployment's origin) and the SDK token, and follow
[SDKs: install and connect](/develop/). It shows on the console's **Workers** page once it has registered. Crystal
`--worker` processes join with a token from **Settings → Workers**: see [Workers](/operate/workers).

::: tip What is Core and what is Pro
Everything in this quickstart is Core. Workflows, rate limiting, the two unique-job release modes, workflow schedules and
alerts need a JoobQ Pro key: see [Licensing: Core and Pro](/evaluate/licensing).
:::
