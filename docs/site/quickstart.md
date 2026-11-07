# Quickstart

This runs a licensed self-hosted JoobQUI server with Docker Compose, creates the first admin and connects a worker.
The files are in the repository: [`deploy/selfhosted.compose.yml`](https://github.com/azutoolkit/joobqui/blob/master/deploy/selfhosted.compose.yml)
and [`deploy/selfhosted.env.example`](https://github.com/azutoolkit/joobqui/blob/master/deploy/selfhosted.env.example).
The full walkthrough, with every secret explained, is
[Deploy self-hosted JoobQUI](https://github.com/azutoolkit/joobqui/blob/master/docs/how-to/deploy-licensed-self-hosted.md).

You need Docker with Compose, a licence key (`jq_lic_...`) from [app.joobq.io](https://app.joobq.io), and the image of
your release (`JOOBQUI_SELF_HOSTED_IMAGE`).

## 1. Create the secrets

From the root of a joobqui checkout (the Compose file reads `../secrets/` relative to `deploy/`; the container runs as
UID 10001, so the files must be readable by it):

```sh
mkdir -p secrets
printf "%s" "jq_lic_paste-your-key-here" > secrets/joobqui_license
openssl rand -hex 32 > secrets/selfhosted_sdk_token
openssl rand -hex 32 > secrets/selfhosted_session_secret
openssl rand -hex 24 > secrets/selfhosted_postgres_password
printf "postgres://joobqui:%s@postgres:5432/joobqui" "$(cat secrets/selfhosted_postgres_password)" > secrets/selfhosted_database_url
printf "%s" "redis://redis:6379/0" > secrets/selfhosted_redis_url   # the bundled Redis (profile redis), for a trial
chmod 444 secrets/*
```

Then `deploy/.env`:

```dotenv
JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:<your release tag>
JOOBQUI_SELF_HOSTED_PUBLIC_ORIGIN=https://queues.example.com
JOOBQUI_SELF_HOSTED_DOMAIN=queues.example.com
```

## 2. Migrate and start

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis --profile https up -d
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui doctor
```

The `https` profile puts Caddy in front and gets a certificate for `JOOBQUI_SELF_HOSTED_DOMAIN` from Let's Encrypt
(ports 80 and 443 must be reachable). `doctor` checks the database, Redis, the session secret and the licence.

## 3. Create the first admin

Sign-up is closed by default. The first account made from the command line is an admin:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create admin@example.com admin
```

It asks for the password twice (or reads `JOOBQUI_ACCOUNT_PASSWORD`). Sign in at `https://queues.example.com/ui/`.

## 4. Connect a worker

The `worker` profile runs the example Python worker (`examples/polyglot-demo/python`) with the SDK token:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis --profile https --profile worker up -d
```

For your own worker, give it `JOOBQ_GATEWAY_URL` (the deployment's origin) and the SDK token, and follow
[SDKs: install and connect](/develop/). It shows on the console's **Workers** page once it has registered.

::: tip What is Core and what is Pro
Everything in this quickstart is Core. Workflows, rate limiting, the two unique-job release modes, workflow schedules and
alerts need a JoobQ Pro key: see [Licensing: Core and Pro](/evaluate/licensing).
:::
