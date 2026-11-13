# Runbook: pre-cutover recovery drill

**Purpose:** prove before cutover (issue #62) that we can restore, rotate, revoke, roll back and survive a dependency
outage using only the written instructions. Every step is run against a staging copy, never production.

**Who:** an operator of the staging self-hosted server and the staging control plane. **Time:** about half a day.
**Related:** `OPERATIONS.md` ("Backup and restore", "Rotating secrets", "Incident checklist", "Migrations", "Authly
identity migration"), `docs/control-plane/go-live.md`, `docs/site/operate/upgrading.md`.

Tick each box as you go and write down the time it took. Stop at the first failure and file it. `[GAP: ...]` marks a
step or expected result that `OPERATIONS.md` does not give: do it, write down what you saw, add it to `OPERATIONS.md`.

Variables used below: `APP` and `CP` (staging base URLs), `DATABASE_URL`, `RESTORE_URL` (a new, empty database),
`ADMIN_URL` (a superuser connection), `JOOBQUI_DATA_DIR` (the `/data` volume). The self-hosted binary is
`./joobqui-selfhosted`. Use a throwaway Redis.

## 1. Backup and restore

**Purpose:** a dump taken while the app runs restores into a fresh database and the app starts on it.
**Preconditions:** staging server running with at least two accounts (one admin), two API tokens and some audit rows.

- [ ] **Record the state and the start time:** `psql "$DATABASE_URL" -c "SELECT (SELECT count(*) FROM accounts) a,
  (SELECT count(*) FROM tokens) t, (SELECT count(*) FROM audit_events) e"`.
- [ ] **Dump with the app running, and copy the data volume at the same time** (`OPERATIONS.md`, "Backup and restore"):
  `pg_dump --format=custom --file=joobqui.dump "$DATABASE_URL"` and `cp -a "$JOOBQUI_DATA_DIR" data-backup`.

- [ ] **Make a change after the dump:** revoke one token in the console (note its id) and create one account.
- [ ] **Restore into a fresh database** with the server stopped: `psql "$ADMIN_URL" -c 'CREATE DATABASE joobqui_restore'`,
  then `pg_restore --clean --if-exists --dbname="$RESTORE_URL" joobqui.dump`.
  [GAP: OPERATIONS.md does not say how to restore into a fresh database; its `pg_restore` example restores over the
  existing `DATABASE_URL`, and it gives no expected duration.]
- [ ] **Start the app on the restored database** (`DATABASE_URL="$RESTORE_URL" ./joobqui-selfhosted`). The log shows the
  pending migrations applying (`JoobQUI.migrate!`); then run `./joobqui-selfhosted doctor`.
  [GAP: OPERATIONS.md does not say what the start-up log or `doctor` shows after a restore.]
- [ ] **Compare:** the row counts equal the first query; the token revoked after the dump works again (state as of the
  dump); the account created after the dump is missing.
- [ ] **Post-restore checklist** (`OPERATIONS.md`): re-check who is an admin (console, Access, or `GET /api/v1/users`);
  revoke again every token revoked after the dump (`DELETE /api/v1/tokens/:id`); erase again anyone erased after the
  dump (`accounts:erase EMAIL --yes`).
- [ ] **Control plane, same drill:** dump with `pg_dump --format=custom`, restore into a new database, run
  `joobqui-control-plane migrate`, then `joobqui-control-plane doctor` (expect `"schema":"current"`) and
  `curl $CP/health/ready` (expect `{"status":"ready"}`). A restored database is older than the Stripe state: maintenance
  re-reads every subscription whose Stripe evidence is older than 6 hours, so wait for it (or trigger a webhook) and run
  the billing query of `docs/runbooks/stripe-billing-test-mode.md` for a paying organization before and after.
  [GAP: OPERATIONS.md does not say how to force the re-read instead of waiting, or how to see that it ran.]

| Date | Who | Outcome | Time taken (dump / restore / app up) |
|---|---|---|---|
| | | | |

## 2. Secret rotation

**Purpose:** `SESSION_SECRET` and `JOOBQUI_SECRETS_KEY` rotate as `OPERATIONS.md` ("Rotating secrets") says.
**Preconditions:** staging server with `JOOBQUI_SECRETS_KEY` set (not the `SESSION_SECRET` fallback), one account with a
second factor, one notification channel with a secret, one signed-in browser session, one API token. Back up the
current values first.

- [ ] **`SESSION_SECRET`:** set a new value (at least 32 characters, not one repeated character) in the environment of
  every process, restart every instance. Expect: the signed-in browser is sent to `/ui/login`; the API token still
  works; the second factor and the channel still work (they are sealed with `JOOBQUI_SECRETS_KEY`). `OPERATIONS.md` says
  it did not observe the sign-out: record it.
- [ ] **`JOOBQUI_SECRETS_KEY`:** set a new value, restart. Expect the log line "its sealed ... cannot be opened with the
  current key" for the channel; the channel stays listed but fails to send; the MFA account's sign-in answers `503` "The
  second factor cannot be read; ask an admin to reset it".
- [ ] **Recovery path:** `./joobqui-selfhosted accounts:mfa:reset EMAIL` (ends sessions, revokes the tokens that account
  made, audited `mfa.reset`), sign in and enrol again; an admin re-enters the channel's URL and key in the console.
- [ ] **Put the old key back** and confirm the old sealed values open again, which proves the key backup works
  (`OPERATIONS.md`: "Back the key up with the database dumps").
- [ ] **`JOOBQUI_PAYLOAD_KEYS` (if used):** add a new `id:key` first, keep the old one, restart enqueuers and workers; a job
  sealed with the old key still runs.
  [GAP: OPERATIONS.md does not say how to check that no job sealed with the old key is left.]

| Date | Who | Outcome | Time taken |
|---|---|---|---|
| | | | |

## 3. Identity key rotation on the control plane

**Purpose:** a staged rotation of the Authly identity key keeps issued credentials valid and a connected self-hosted
server checking in. **Preconditions:** staging control plane (`JOOBQUI_AUTH_MODE=authly`) and a staging self-hosted server
connected to it (`license:status` exits 0). Keep the current `signing_key.pem`.

- [ ] **Generate the new key in a new directory** (the script never overwrites):

  ```bash
  python3 scripts/init-authly-signing.py --directory secrets/authly-v3 --key-id identity-v3
  ```

  Expect one JSON line with `key_id`, `signing_key_file` and `public_keys_file`.
- [ ] **Build the overlap ring:** `authly_public_keys.json` must hold both `identity-v2` and `identity-v3` (a JSON object
  of key id to PEM). The script writes only the new key, so merge the old entry by hand.
  [GAP: OPERATIONS.md says "publish the new public key to all verifiers first, keeping the old public key" but not how
  to build the two-key file.]
- [ ] **Self-hosted trust is compiled in** (`src/services/licensing/trusted_keys.cr`: add the new key beside the old one
  and ship an image first; a release build ignores `JOOBQUI_LICENSE_PUBLIC_KEYS`). Deploy that image to the staging
  self-hosted server before switching the portal.
  [GAP: OPERATIONS.md does not say a self-hosted image carrying the new public key must be released before the switch.]
- [ ] **Publish the ring, then switch:** upload the two-key `authly_public_keys.json`, deploy, check
  `curl $CP/.well-known/jwks.json` lists both keys; then upload the new `signing_key.pem` as `authly_signing_key.pem`,
  set `JOOBQUI_AUTH_KEY_ID=identity-v3`, redeploy. `serve` refuses to start if the active id is not in the ring.
- [ ] **Check:** `joobqui-control-plane doctor` prints `"identity":"configured"`; a portal sign-in works; on the connected
  server run `./joobqui-selfhosted license:refresh` then `./joobqui-selfhosted license:status` (both exit 0) and
  `GET $APP/api/v1/capabilities`. Wait past the longest credential lifetime (one hour) and repeat.
  [GAP: OPERATIONS.md does not state the expected output of a check-in after a rotation, or that go-live.md's switch to
  `identity-v2` signed everyone out and forced servers to reconnect: record whether this drill does the same.]
- [ ] **Retire the old key** only after that hour and once no licence signed with it can still be valid (the
  `trusted_keys.cr` comment): remove `identity-v2` from the ring, redeploy, check again.

| Date | Who | Outcome | Time taken |
|---|---|---|---|
| | | | |

## 4. Revocation

**Purpose:** a revoked token and an ended session stop working inside the documented window, with audit rows.
**Preconditions:** admin console session, `TOKEN` (made in the console), a second account signed in with a cookie jar.

- [ ] **Token works:** `curl -H "Authorization: Bearer $TOKEN" $APP/api/v1/queues` answers `200`.
- [ ] **Revoke it** in the console (Access, tokens), or `DELETE /api/v1/tokens/:id` from the admin session. Note the time.
  Repeat the request until it fails. Expect `401` at once: `OPERATIONS.md` says the token is looked up on every request.
- [ ] **Active session:** `curl -b jar $APP/api/v1/session` answers `200`. As admin deactivate the account
  (`PUT /api/v1/users/:id` with `{"active": false}`, or Access). Repeat the request every 5 seconds; expect `401` within
  30 seconds (`AccountStanding` is cached 30 s). Record the seconds.
- [ ] **Plain sign-out:** `DELETE /api/v1/session` with the cookie, then reuse the old cookie. Expect `401` (a Redis
  revocation).
  [GAP: OPERATIONS.md gives no time bound for a plain sign-out, only that the cookie works again if Redis was emptied.]
- [ ] **Audit rows:** `GET /api/v1/audit` (admin) shows `token.revoke` (target `id N`), `user.deactivate` and
  `session.sign_out`, with actor and time. No secret appears in them.
- [ ] **Control plane:** the commands are `joobqui-control-plane sessions-revoke-all` (all browser sessions and OAuth
  tokens) and `token-revoke` (secret in `JOOBQUI_REVOKE_TOKEN`). Run `sessions-revoke-all` on staging and confirm a
  signed-in portal session is refused on its next request.
  [GAP: OPERATIONS.md does not give the expected time or message after `sessions-revoke-all`.]

| Date | Who | Outcome | Time taken (token / session) |
|---|---|---|---|
| | | | |

## 5. Rollback

**Purpose:** a deploy can be undone to the previous image, and the migrations that cannot be undone are known.
**Preconditions:** staging pinned to an immutable tag (`:vX.Y.Z` or `:sha-<12 characters>`, `JOOBQUI_SELF_HOSTED_IMAGE`);
a dump from section 1 taken just before.

- [ ] **Record** the running tag and `SELECT count(*) FROM cql_schema_migrations` on the database.
- [ ] **Deploy the new build.** Migrations run at start (self-hosted) or as `joobqui-control-plane migrate` (control
  plane); the server refuses an unmigrated database. Check `./joobqui-selfhosted doctor` and the console's Workers page.
- [ ] **Roll back:** start the previous image tag again. Per `docs/site/operate/upgrading.md` the server never undoes a
  migration: if the older version cannot run on the newer schema, restore the dump (section 1).
  [GAP: OPERATIONS.md has no rollback section: it does not say which migrations are backward compatible, how to tell
  whether the previous image runs on the new schema, or that the control plane rolls back by image and not by `down`
  (that is in `docs/control-plane/control-plane-operations.md`). Its "Migrations" section only warns that `down` drops
  columns and tables with their data: never run it on staging data you need.]
- [ ] **Retire Starter and Team (control plane).** Migration `20261112000002_retire_starter_and_team` cannot be undone by
  `down`: the rows stay Pro. On a restored copy: run the pre-check from `OPERATIONS.md` ("Stripe", no subscription on a
  Starter or Team price), stop every old instance, run `joobqui-control-plane migrate`, then
  `psql "$DATABASE_URL" -c "SELECT tier, count(*) FROM billing_accounts GROUP BY 1"`. Expect no `starter` or `team` rows; a migrated Team organization has `extra_deployments` 2. Roll the control plane back
  to the previous image, trigger one Stripe event, and look again: old code writes `tier='team'` or `'starter'` back.
  Expected recovery per `OPERATIONS.md`: after the deploy completes, run the migration again (it is idempotent).
  [GAP: OPERATIONS.md does not say how to run only that migration again, or how to roll back to the old image without the
  old code rewriting tiers.]

| Date | Who | Outcome | Time taken (deploy / rollback) |
|---|---|---|---|
| | | | |

## 6. Failure injection

**Purpose:** the app reports a dependency outage and comes back when it returns.
**Preconditions:** a staging stack you may stop, and light traffic running: `while sleep 1; do curl -s -o /dev/null -w
'%{http_code}\n' -H "Authorization: Bearer $TOKEN" $APP/api/v1/queues; done`.

- [ ] **Stop Redis** for two minutes. Record the codes. `/api/v1` answers `503` `unavailable` for a `Redis::Error`. Probe:
  `curl -i $APP/joobq/health/check` (the self-hosted health check) and, on the control plane, `curl -i $CP/health/ready`.
  The control plane's readiness checks PostgreSQL only (`CQL::Migrator.ready?`; customer Redis is not part of it).
  [GAP: OPERATIONS.md does not say what the self-hosted `/joobq/health/check` reports while Redis or PostgreSQL is down;
  the library handler (`lib/joobq/src/joobq/api_server.cr`) returns a fixed `{"status":"OK"}`, so expect it NOT to report
  the outage: file that as a finding.]
- [ ] **Start Redis** and watch the traffic without restarting the app. Expect the `200`s to return.
  [GAP: OPERATIONS.md ("Recovery after losing Redis") says to restart instances and workers after Redis returns, and not
  whether the app recovers by itself: record whether a restart was needed.]
- [ ] **Stop PostgreSQL** for two minutes under traffic. On the control plane `/health/ready` answers `503`
  `{"status":"unavailable"}` while `/health/live` stays `200`. Start PostgreSQL; `/health/ready` returns `200` `ready`
  without a restart. Record the self-hosted codes: [GAP: OPERATIONS.md does not describe self-hosted behaviour while
  PostgreSQL is down, or the recovery.]
- [ ] **Boot while a dependency is down** (`src/initializers/boot.cr`): with PostgreSQL stopped, start the server with
  `JOOBQUI_BOOT_WAIT_SECONDS=20`; the log says "trying again in Ns" (pauses 1, 2, 4, 8 s); start PostgreSQL inside the
  window and the server comes up; repeat and leave it down: after 20 seconds one line `ERROR: ... did not recover within
  20 seconds ... Is PostgreSQL (DATABASE_URL) and Redis (REDIS_HOST) reachable?` and exit status 1. The default is 60
  (0 to 3600).
  [GAP: OPERATIONS.md only names the variable and "the existing PostgreSQL retry policy"; it gives neither the default,
  the message nor the exit status.]

| Date | Who | Outcome | Time taken (outage / recovery) |
|---|---|---|---|
| | | | |

## Summary

| Section | Date | Who | Outcome | Time taken |
|---|---|---|---|---|
| 1 Backup and restore | | | | |
| 2 Secret rotation | | | | |
| 3 Identity key rotation | | | | |
| 4 Revocation | | | | |
| 5 Rollback | | | | |
| 6 Failure injection | | | | |

Post the table on issue #62.

## If something fails

Any step that fails becomes its own bug issue; correct `OPERATIONS.md` where the runbook was wrong.

| Symptom | Check |
|---|---|
| Server stops after the restore with "exists but its key is missing" | The `JOOBQUI_DATA_DIR` copy and `joobqui.key` (or `JOOBQUI_BOOTSTRAP_KEY`) were not restored with the dump |
| Channels or second factors unreadable | `JOOBQUI_SECRETS_KEY` is not the one that sealed them; put the old key back |
| `serve` refuses after a key switch | The active `JOOBQUI_AUTH_KEY_ID` is not in `authly_public_keys.json` |
| Revoked token still works | Look for a second instance on another database, or a token from `JOOBQUI_API_TOKENS` (only removing its hash and restarting revokes it) |

## Definition of done

All six sections have a results row with the outcome of a real run, every `[GAP]` is either closed in `OPERATIONS.md` or
filed as an issue, and a second person who did not write this runbook reproduces one step (the restore in section 1 or
the revocation in section 4) from the written instructions alone, and signs their name in its results row.
