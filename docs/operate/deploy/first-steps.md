# First sign-in

The server is up. Three things remain before it is useful: someone who can sign in, a token for workers, and a check.

## 1. Sign in

A new server has no accounts. Sign-up is closed by default, so the first account is made from the command line, with
the server's environment. The first account is an admin:

```sh
./joobqui accounts:create admin@example.com admin            # password from JOOBQUI_ACCOUNT_PASSWORD, or asked twice
./joobqui invites:create 7 --role operator                    # a one-use sign-up invite code, valid 7 days
```

In Compose, run them in the server's container:
`docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create ...`.

Then sign in at `https://jobs.example.com/ui/` with the email and the password. Keep one admin with a password even
when everyone else uses single sign-on: it is the way in when the provider is down. See
[Accounts, SSO, 2FA, roles](../access.md).

## 2. Set the SDK token

Workers in the nine SDK languages authenticate with one token. As an admin, open **Settings → Security**, set
**SDK gateway token** to a long random value and save. It applies within seconds, on every instance.

![The console's Settings page on its Security tab, with the SDK gateway token field among the security settings and a Save button.](../../screenshots/settings-security-light.webp)

*Settings → Security: the SDK gateway token every worker sends (mock data).*

```sh
openssl rand -hex 32
```

Until it is set the gateway answers `503 sdk_token_not_configured`. A token shorter than 32 characters is refused.

## 3. Check

```sh
./joobqui doctor                                            # database, Redis, session secret
curl -sS https://jobs.example.com/api/v1/capabilities       # what this server has on, without sign-in
```

## Next

- Connect a worker: [Workers](../../workers/README.md).
- Mail, for password resets and email alerts: **Settings → Mail** ([Settings in the console](../configuration.md)).
- A Prometheus scrape and what to alert on: [Monitoring](../monitoring.md).
- Backups, before the first real job: [Backups and retention](../retention.md).
