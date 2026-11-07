---
description: Run a licensed self-hosted JoobQUI with the Docker Compose file in deploy/, create the first admin and connect a worker.
---

# Install with Docker Compose

*Self-hosted · JoobQUI*

The repository has the files: `deploy/selfhosted.compose.yml` and `deploy/selfhosted.env.example`. You need Docker with
Compose, a checkout of the joobqui repository at your release, a licence key (`jq_lic_...`) from the portal
([Buy a licence and register deployments](../control-plane/deployments.md)), and the image of your release
(`JOOBQUI_SELF_HOSTED_IMAGE`).

{% stepper %}
{% step %}
## Create the secrets

From the root of the joobqui checkout (the Compose file reads `../secrets/` relative to `deploy/`; the container runs as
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

For production, put the URL of your own Redis (6.2 or newer) in `secrets/selfhosted_redis_url` and leave out the `redis`
profile below.
{% endstep %}

{% step %}
## Write deploy/.env

```text
JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:<your release tag>
JOOBQUI_SELF_HOSTED_PUBLIC_ORIGIN=https://queues.example.com
JOOBQUI_SELF_HOSTED_DOMAIN=queues.example.com
```

The origin must be the one you registered for the deployment in the portal.
{% endstep %}

{% step %}
## Migrate and start

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis --profile https up -d
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui doctor
```

The `https` profile puts Caddy in front and gets a certificate for `JOOBQUI_SELF_HOSTED_DOMAIN` from Let's Encrypt
(ports 80 and 443 must be reachable). `doctor` checks the database, Redis, the session secret and the licence.
{% endstep %}

{% step %}
## Create the first admin

Sign-up is closed by default (`JOOBQUI_SIGNUP=closed`). The first account made from the command line is an admin:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create admin@example.com admin
```

It asks for the password twice (or reads `JOOBQUI_ACCOUNT_PASSWORD`). Sign in at `https://queues.example.com/ui/`. More
people: `./joobqui invites:create 7 --role operator` prints a one-use sign-up code, or see
[Configure RBAC, SSO and MFA](/docs/how-to/configure-rbac-sso-and-mfa).
{% endstep %}

{% step %}
## Connect a worker

The `worker` profile runs the example Python worker (`examples/polyglot-demo/python`) with the SDK token:

```sh
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis --profile https --profile worker up -d
```

Your own worker needs the deployment's origin (`JOOBQ_GATEWAY_URL` in the examples) and the content of
`secrets/selfhosted_sdk_token`: see [Connect SDK workers](/docs/how-to/connect-your-environment). It shows on the
console's **Workers** page once it has registered.
{% endstep %}
{% endstepper %}

{% hint style="info" %}
Everything here is Core. Workflows, alerts, rate limiting, the two unique-job release modes and workflow schedules need
a JoobQ Pro key: [Install the licence and the Pro key](licence.md).
{% endhint %}
