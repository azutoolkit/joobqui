# Runbook: pre-cutover recovery drill

**Purpose:** prove before cutover (issue #62) that we can restore, rotate, revoke, roll back and survive a dependency
outage using only the written instructions. Every step is run against a staging copy, never production.

**Who:** an operator of the staging self-hosted server and the staging control plane. **Time:** about half a day.
**Related:** `OPERATIONS.md` ("Backup and restore", "Rotating secrets", "Incident checklist", "Migrations", "Authly
identity migration"), `docs/control-plane/go-live.md`, `docs/site/operate/upgrading.md`.

**Preconditions (check before every section):** `APP`, `CP` and `DATABASE_URL` name staging hosts by hostname (read them
out loud: no production host, no production database); `joobqui-control-plane doctor` on the control plane prints
`"billing":"test"` (or `"disabled"`), never `"live"`; Redis is a throwaway instance used by nothing else; a fresh dump
from section 1 exists. Steps marked **WARNING** destroy or replace state: run them only after that check.

Tick each box as you go and time each step (`time <command>`, or the clock for console steps). There is no RTO target
to pass or fail against: record the times so one can be set. Stop at the first failure and file it. `[GAP: ...]` marks
a step or expected result that `OPERATIONS.md` does not give: do it, write down what you saw, add it to `OPERATIONS.md`.

Variables used below: `APP` and `CP` (staging base URLs), `DATABASE_URL` (staging), `ADMIN_URL` (a superuser connection
to the staging PostgreSQL server), `RESTORE_URL` (built in section 1), `JOOBQUI_DATA_DIR` (the `/data` volume). The
self-hosted binary is `./joobqui-selfhosted`.

## 1. Backup and restore

**Purpose:** a dump and a copy of the data volume, taken while the app runs, restore together into a fresh database and
a new directory, and the app starts on them with its secrets readable.
**Preconditions:** staging server running with at least two accounts (one admin, one with a second factor), two API
tokens, one notification channel with a secret pointing at a test receiver, and some audit rows.

- [ ] **Count and dump in the same quiet moment.** The app writes `audit_events` all the time: stop console use and SDK
  workers for a minute, then run, back to back:

  ```bash
  psql "$DATABASE_URL" -c "SELECT (SELECT count(*) FROM accounts) a, (SELECT count(*) FROM tokens) t,
    (SELECT count(*) FROM audit_events) e"
  time pg_dump --format=custom --file=joobqui.dump "$DATABASE_URL"
  cp -a "$JOOBQUI_DATA_DIR" data-backup      # joobqui.conf and joobqui.key (OPERATIONS.md, "The data volume")
  ```

  If `JOOBQUI_BOOTSTRAP_KEY` is set instead of `joobqui.key`, save its value with the dump.
- [ ] **Make a change after the dump:** revoke one token in the console (note its id) and create one account.
- [ ] **Create the restore database and check it before restoring.** Use a new name; never reuse `DATABASE_URL`:

  ```bash
  psql "$ADMIN_URL" -c 'CREATE DATABASE joobqui_restore_drill'
  RESTORE_URL="postgres://USER:PASSWORD@STAGING_HOST:5432/joobqui_restore_drill"
  [ "$RESTORE_URL" != "$DATABASE_URL" ] && psql "$RESTORE_URL" -Atc "SELECT current_database(),
    (SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public')"
  ```

  Expect `joobqui_restore_drill|0`. Anything else: stop.
- [ ] **Restore:** `time pg_restore --no-owner --no-privileges --dbname="$RESTORE_URL" joobqui.dump`. A fresh database
  needs neither `--clean` nor `--if-exists`.
  [GAP: OPERATIONS.md's `pg_restore` example restores over the existing `DATABASE_URL` with `--clean --if-exists`; it does
  not show a restore into a fresh database or give an expected duration.]
- [ ] **Restore the data volume with the database. WARNING: stop the live staging server and its workers first** (the
  copy holds the same licence and installation key, so two servers would check in as one deployment). Then:

  ```bash
  cp -a data-backup data-restore && chmod 700 data-restore
  env -u SESSION_SECRET -u JOOBQUI_SECRETS_KEY -u JOOBQUI_PAYLOAD_KEYS \
    JOOBQUI_DATA_DIR="$PWD/data-restore" DATABASE_URL="$RESTORE_URL" ./joobqui-selfhosted
  ```

  Unset only the secrets the setup page generated (they are then read from `joobqui.conf`; the environment would win
  over them and the drill would prove nothing). Keep any you set yourself. The log shows the pending migrations applying
  (`JoobQUI.migrate!`).
  [GAP: OPERATIONS.md does not say what the start-up log shows after a restore.]
- [ ] **Doctor:** with the same environment, `./joobqui-selfhosted doctor` prints one JSON line
  `{"status":…,"database":…,"redis":…,"session":…,"license":…}` (`src/cli/self_hosted_cli.cr`); `"status":"ok"` and exit 0
  when all four are true, else `"degraded"` and exit 1. `session` checks that `SESSION_SECRET` in the process is at least 32
  bytes: the bootstrap file fills it in before `doctor` runs (`src/self_hosted.cr`), so `false` means the file did not
  come back or holds no secret.
- [ ] **Compare:** the row counts equal the first query (audit rows may differ by the few written between count and
  dump: note them); the token revoked after the dump works again (state as of the dump); the new account is missing.
- [ ] **Sealed secrets open:** as admin, `POST $APP/api/v1/notification-channels/:id/test` answers `"ok":true` (it sends a
  real test notification); the second-factor account signs in (`POST /api/v1/session`, `401 mfa_required` with a
  `challenge`, then `POST /api/v1/session/mfa` with `{challenge, code}` answers `200`). A `503` "The second factor cannot
  be read" or the log line "cannot be opened with the current key" means the data volume and the dump were not restored
  together.
- [ ] **Post-restore checklist** (`OPERATIONS.md`): re-check who is an admin (console, Access, or `GET /api/v1/users`);
  revoke again every token revoked after the dump (`DELETE /api/v1/tokens/:id`); erase again anyone erased after the
  dump (`accounts:erase EMAIL --yes`); `./joobqui-selfhosted license:status` exits 0; `GET $APP/api/v1/capabilities`
  answers `200`; `doctor` prints `"status":"ok"`; the console's Workers page lists the workers once they are restarted.
- [ ] **Control plane, same drill, on a staging copy with Stripe test keys only:** `pg_dump --format=custom`, create a new
  database as above (`CP_RESTORE_URL`, same pre-check), `pg_restore --no-owner --no-privileges`, then with
  `DATABASE_URL="$CP_RESTORE_URL"` run `joobqui-control-plane migrate`, `joobqui-control-plane doctor` (expect
  `"schema":"current"` and `"billing":"test"`), `joobqui-control-plane serve`, and `curl $CP/health/ready` (expect
  `{"status":"ready"}`). A restored database is older than the Stripe state: maintenance re-reads up to 20 subscriptions
  whose Stripe evidence is older than 6 hours per pass (`Billing#reconcile_stale`), so wait for it (or trigger a webhook)
  and run the billing query of `docs/runbooks/stripe-billing-test-mode.md` for a paying organization before and after.
  [GAP: OPERATIONS.md does not say how to force the re-read instead of waiting, or how to see that it ran.]

| Date | Who | Outcome | Time taken (dump / restore / app up) | Second person |
|---|---|---|---|---|
| | | | | |

## 2. Secret rotation

**Purpose:** `SESSION_SECRET` and `JOOBQUI_SECRETS_KEY` rotate as `OPERATIONS.md` ("Rotating secrets") says, and the key
backup brings the sealed values back.
**Preconditions:** staging server with `JOOBQUI_SECRETS_KEY` set (not the `SESSION_SECRET` fallback), one account with a
second factor, one notification channel with a secret, one signed-in browser session, one API token. Back up the
current values first.

- [ ] **`SESSION_SECRET`:** set a new value (at least 32 characters, not one repeated character) in the environment of
  every process, restart every instance. Expect: the signed-in browser is sent to `/ui/login`; the API token still
  works; the second factor and the channel still work (they are sealed with `JOOBQUI_SECRETS_KEY`). `OPERATIONS.md` says
  it did not observe the sign-out: record it.
- [ ] **`JOOBQUI_SECRETS_KEY`. WARNING: sealed values become unreadable until the old key is back.** Set a new value,
  restart. Expect the log line "Channel N: its sealed … cannot be opened with the current key (JOOBQUI_SECRETS_KEY
  changed?)"; the channel stays listed but its test fails; finishing the MFA account's sign-in (`POST /session/mfa` with a
  code) answers `503` "The second factor cannot be read; ask an admin to reset it."
- [ ] **Put the old key back at once,** before any reset or re-entry, restart, and confirm the channel test answers
  `"ok":true` and the MFA sign-in works: this proves the key backup (`OPERATIONS.md`: "Back the key up with the database
  dumps"). A reset or re-entry under the new key would overwrite the old sealed values and make this check meaningless.
- [ ] **Recovery path, last.** Set the new key again and restart. **WARNING:** `./joobqui-selfhosted accounts:mfa:reset
  EMAIL` ends the account's sessions and revokes the tokens it made (audited `mfa.reset`); sign in and enrol again; an
  admin re-enters the channel's secret fields in the console. Back up the new key: the old one no longer opens anything.
- [ ] **`JOOBQUI_PAYLOAD_KEYS` (if used):** add a new `id:key` first, keep the old one, restart enqueuers and workers; a job
  sealed with the old key still runs.
  [GAP: OPERATIONS.md does not say how to check that no job sealed with the old key is left.]

| Date | Who | Outcome | Time taken | Second person |
|---|---|---|---|---|
| | | | | |

## 3. Identity key rotation on the control plane

**Purpose:** a staged rotation of the Authly identity key keeps issued credentials valid and a connected self-hosted
server checking in. **Preconditions:** staging control plane (`JOOBQUI_AUTH_MODE=authly`) and a staging self-hosted server
connected to it (`license:status` exits 0). Keep the current key directory (`secrets/authly-v2`).

- [ ] **Generate the new key in a new directory** (the script refuses to overwrite: "Files already exist; generate
  rotations in a new directory"):

  ```bash
  python3 scripts/init-authly-signing.py --directory secrets/authly-v3 --key-id identity-v3
  ```

  Expect one JSON line with `key_id`, `signing_key_file` and `public_keys_file`; the directory holds `signing_key.pem`,
  `public_key.pem` and `public_keys.json` (an object of key id to PEM, with the new key only).
- [ ] **Build the overlap ring:** `jq -s add secrets/authly-v2/public_keys.json secrets/authly-v3/public_keys.json >
  ring.json`, then check `jq keys ring.json` lists `identity-v2` and `identity-v3`. The ring takes 1 to 8 keys
  (`src/services/identity/settings.cr`).
  [GAP: OPERATIONS.md says "publish the new public key to all verifiers first, keeping the old public key" but not how
  to build the two-key file.]
- [ ] **Self-hosted trust is compiled in.** Add `"identity-v3" => "<PEM of secrets/authly-v3/public_key.pem>"` beside
  `identity-v2` in `TrustedKeys::BAKED` (`src/services/licensing/trusted_keys.cr`), build the image
  (`docker build -f Dockerfile.selfhosted …`, a `--release` build) and deploy it to the staging self-hosted server
  before switching the portal. Staging must run that rebuilt image: a release build ignores `JOOBQUI_LICENSE_PUBLIC_KEYS`
  and `_FILE`, and `Dockerfile.selfhosted` refuses a binary that trusts anything but the compiled-in keys.
  [GAP: OPERATIONS.md does not say a self-hosted image carrying the new public key must be released before the switch.]
- [ ] **Publish the ring, then switch.** The variables are `JOOBQUI_AUTH_PUBLIC_KEYS_FILE`, `JOOBQUI_AUTH_SIGNING_KEY_FILE`
  and `JOOBQUI_AUTH_KEY_ID` (`deploy/compose.authly.yml`; on Render the Secret Files `authly_public_keys.json` and
  `authly_signing_key.pem`, `render.yaml`). Publish `ring.json` as the public keys, deploy, check
  `curl $CP/.well-known/jwks.json` lists both keys; then publish `secrets/authly-v3/signing_key.pem` as the signing key,
  set `JOOBQUI_AUTH_KEY_ID=identity-v3`, redeploy. `serve` refuses to start with "Active signing key is not in
  verification key ring" if the active id is not in the ring.
- [ ] **Check:** `joobqui-control-plane doctor` prints `"identity":"configured"`; a portal sign-in works; on the connected
  server run `./joobqui-selfhosted license:refresh` then `./joobqui-selfhosted license:status` (both exit 0) and
  `GET $APP/api/v1/capabilities`. Wait past the longest credential lifetime (one hour) and repeat.
  [GAP: OPERATIONS.md does not state the expected output of a check-in after a rotation, or that go-live.md's switch to
  `identity-v2` signed everyone out and forced servers to reconnect: record whether this drill does the same.]
- [ ] **Retire the old key** only after that hour and once no licence signed with it can still be valid (the
  `trusted_keys.cr` comment): remove `identity-v2` from the ring, redeploy, check again. Remove it from `BAKED` in a
  later self-hosted image, after the last licence signed by it has expired.

| Date | Who | Outcome | Time taken | Second person |
|---|---|---|---|---|
| | | | | |

## 4. Revocation

**Purpose:** a revoked token and an ended session stop working inside the documented window, with audit rows.
**Preconditions:** run after section 3. `TOKEN` (made in the console), an admin console session and a second account,
each in its own cookie jar. A stored API token, even an admin's, gets `403 session_required` on token and user changes,
and every state-changing call with a cookie needs `-H 'X-Requested-With: joobqui'`:

```bash
H=(-H 'Content-Type: application/json' -H 'X-Requested-With: joobqui')
curl -c admin.jar "${H[@]}" -d "$(jq -n --arg u "$ADMIN_EMAIL" --arg p "$ADMIN_PASSWORD" '{user:$u,password:$p}')" \
  $APP/api/v1/session                      # an admin with a second factor: finish with POST /api/v1/session/mfa
curl -c user.jar "${H[@]}" -d "$(jq -n --arg u "$USER_EMAIL" --arg p "$USER_PASSWORD" '{user:$u,password:$p}')" \
  $APP/api/v1/session
```

- [ ] **Token works:** `curl -H "Authorization: Bearer $TOKEN" $APP/api/v1/queues` answers `200`.
- [ ] **Revoke it** in the console (Access, tokens), or find its id with `curl -b admin.jar $APP/api/v1/tokens` and run
  `curl -b admin.jar "${H[@]}" -X DELETE $APP/api/v1/tokens/ID`. Note the time. Repeat the request until it fails.
  Expect `401` at once: `OPERATIONS.md` says the token is looked up on every request.
- [ ] **Active session:** `curl -b user.jar $APP/api/v1/session` answers `200`. Deactivate the account:
  `curl -b admin.jar "${H[@]}" -X PUT -d '{"active": false}' $APP/api/v1/users/ID` (or Access). Deactivation ends the
  account's sessions when it commits (`AccountDirectory`), so expect `401` on the next request; 30 seconds (the
  `AccountStanding` cache) is only the upper bound, for an instance that missed it. Record the seconds.
- [ ] **Plain sign-out:** sign the second account in again, `curl -b user.jar "${H[@]}" -X DELETE $APP/api/v1/session`,
  then reuse the old cookie. Expect `401` (a Redis revocation).
  [GAP: OPERATIONS.md gives no time bound for a plain sign-out, only that the cookie works again if Redis was emptied.]
- [ ] **Audit rows:** `curl -b admin.jar $APP/api/v1/audit` shows `token.revoke` (target `id N`), `user.deactivate` and
  `session.sign_out`, with actor and time. No secret appears in them.
- [ ] **Control plane `token-revoke`** (only with a legacy control token; under Authly `token` is refused with "Use
  client-create with Authly"): `JOOBQUI_REVOKE_TOKEN=<secret> joobqui-control-plane token-revoke` marks the control
  token, session or browser session with that hash revoked (and revokes a JWT in Authly) and prints "Token revoked."
  whether or not anything matched: check by calling with the token afterwards.
- [ ] **Control plane `sessions-revoke-all`, last in this section and after section 3. WARNING: staging only; check
  `doctor` prints `"billing":"test"` and the host is staging.** In one transaction (`src/cli/control_plane_cli.cr`) it
  sets `revoked_at` on every unrevoked row of `control_tokens`, `control_sessions`, `control_browser_sessions` and
  `licensed_access_tokens` for every organization, deletes all `licensed_oauth_codes` and `authly_states`, revokes every
  `authly_clients` row for good (machine clients must be made again with `client-create`), writes one
  `security.sessions.revoke_all` row per organization in `control_audit`, prints "All sessions and access tokens
  revoked." and exits 0. Confirm a signed-in portal session is refused on its next request.
  [GAP: OPERATIONS.md does not give the expected time or message after `sessions-revoke-all`, or whether the connected
  self-hosted server (its `licensed_access_tokens` revoked) recovers by itself or must reconnect: record it.]

| Date | Who | Outcome | Time taken (token / session) | Second person |
|---|---|---|---|---|
| | | | | |

## 5. Rollback

**Purpose:** a deploy can be undone to the previous image, and the migrations that cannot be undone are known.
**Preconditions:** staging pinned to an immutable tag (`:vX.Y.Z` or `:sha-<12 characters>`, `JOOBQUI_SELF_HOSTED_IMAGE`);
a dump from section 1 taken just before.

- [ ] **Record** the running tag and `SELECT count(*) FROM cql_schema_migrations` on the database.
- [ ] **Deploy the new build. WARNING: migrations change the staging schema.** They run at start (self-hosted) or as
  `joobqui-control-plane migrate` (control plane); the server refuses an unmigrated database. Check
  `./joobqui-selfhosted doctor` and the console's Workers page.
- [ ] **Roll back:** start the previous image tag again. Per `docs/site/operate/upgrading.md` the server never undoes a
  migration: if the older version cannot run on the newer schema, restore the dump (section 1).
  [GAP: OPERATIONS.md has no rollback section: it does not say which migrations are backward compatible, how to tell
  whether the previous image runs on the new schema, or that the control plane rolls back by image and not by `down`
  (that is in `docs/control-plane/control-plane-operations.md`). Its "Migrations" section only warns that `down` drops
  columns and tables with their data: never run it on staging data you need.]
- [ ] **Retire Starter and Team (control plane).** Migration `20261112000002_retire_starter_and_team` cannot be undone by
  `down`: the rows stay Pro. Preconditions: a restored copy (section 1) from a dump taken before that migration ran,
  with Stripe **test** keys only (`doctor` prints `"billing":"test"`), so maintenance and licence notices cannot mail or
  charge real customers. On that copy:
  1. `psql "$CP_RESTORE_URL" -c "SELECT 1 FROM cql_schema_migrations WHERE version = 20261112000002"` returns no row;
     otherwise the migration already ran and this step proves nothing.
  2. Seed one Starter and one Team organization: `UPDATE billing_accounts SET tier = 'starter' WHERE organization_id =
     '…'` (and `'team'` for another), noting each one's `extra_deployments`.
  3. Run the pre-check from `OPERATIONS.md` ("Retiring Starter and Team": no subscription on a Starter or Team price),
     stop every old instance, run `DATABASE_URL="$CP_RESTORE_URL" joobqui-control-plane migrate`.
  4. `psql "$CP_RESTORE_URL" -c "SELECT tier, count(*) FROM billing_accounts GROUP BY 1"`: no `starter` or `team` rows;
     the Team organization has its `extra_deployments` plus 2 (capped at 100) and one `migration.retire_team` audit row.
  5. Roll the control plane back to the previous image, trigger one Stripe test event, and look again: old code writes
     `tier='team'` or `'starter'` back. Expected recovery per `OPERATIONS.md`: once the deploy completes, run the
     migration's statements again with the `psql` snippet there (`migrate` does not re-run an applied version; this holds
     only because step 3 ran the migration here with the current body, which writes the marker rows: on a copy whose ledger
     already records this version from the old body there are no markers, so use the tier-only snippet in `OPERATIONS.md`
     instead). They are safe to repeat: the Team organization keeps the `extra_deployments` it had after step 4 (no second +2), is Pro again
     with no single sign-on, and has exactly one `migration.retire_team` row:
     `SELECT count(*) FROM control_audit WHERE action = 'migration.retire_team' AND organization_id = '…'`.
  [GAP: OPERATIONS.md does not say how to roll back to the old image without the old code rewriting tiers.]

| Date | Who | Outcome | Time taken (deploy / rollback) | Second person |
|---|---|---|---|---|
| | | | | |

## 6. Failure injection

**Purpose:** the app reports a dependency outage and comes back when it returns.
**Preconditions:** a staging stack you may stop, and light traffic running: `while sleep 1; do curl -s -o /dev/null -w
'%{http_code}\n' -H "Authorization: Bearer $TOKEN" $APP/api/v1/queues; done`. Use `./joobqui-selfhosted doctor` as the
self-hosted readiness probe throughout (`"status":"degraded"`, exit 1, with `"redis":false` or `"database":false`).

- [ ] **Stop Redis for two minutes. WARNING: staging's throwaway Redis only.** Record the codes. `/api/v1` answers `503`
  `unavailable` for a `Redis::Error`. Probe: `doctor`, `curl -i $APP/joobq/health/check` (the self-hosted health check)
  and, on the control plane, `curl -i $CP/health/ready`. The control plane's readiness checks PostgreSQL only
  (`CQL::Migrator.ready?`; customer Redis is not part of it).
  [GAP: OPERATIONS.md does not say what the self-hosted `/joobq/health/check` reports while Redis or PostgreSQL is down;
  the library handler (`lib/joobq/src/joobq/api_server.cr`) returns a fixed `{"status":"OK"}`, so expect it NOT to report
  the outage: file that as a finding.]
- [ ] **Start Redis** and watch the traffic without restarting the app. Expect the `200`s to return.
  [GAP: OPERATIONS.md ("Recovery after losing Redis") says to restart instances and workers after Redis returns, and not
  whether the app recovers by itself: record whether a restart was needed.]
- [ ] **Stop PostgreSQL for two minutes under traffic. WARNING: staging only.** On the control plane `/health/ready`
  answers `503` `{"status":"unavailable"}` while `/health/live` stays `200`. Start PostgreSQL; `/health/ready` returns
  `200` `ready` without a restart. Record the self-hosted codes and `doctor`: [GAP: OPERATIONS.md does not describe
  self-hosted behaviour while PostgreSQL is down, or the recovery.]
- [ ] **Boot while PostgreSQL is down** (`src/initializers/boot.cr`, `Boot.retry("applying the database migrations")`):
  start the server with `JOOBQUI_BOOT_WAIT_SECONDS=20`; the log says "applying the database migrations failed (…); trying
  again in Ns" with pauses 1, 2, 4, 8 s; start PostgreSQL inside the window and the server comes up. Repeat and leave it
  down: about 15 seconds in (the next 8 s pause would pass the 20 s window) it prints one line and exits with status 1:
  `ERROR: applying the database migrations failed and did not recover within 20 seconds: <message>. Is PostgreSQL
  (DATABASE_URL) and Redis (REDIS_HOST) reachable?` The default window is 60 seconds (0 to 3600).
- [ ] **Boot while Redis is down:** the same with PostgreSQL up and Redis stopped. The retried step is "reading the event
  stream" (`src/services/api/server.cr`); expect the same messages with that name, recovery when Redis starts inside the
  window, and the `ERROR: reading the event stream failed …` line and exit 1 when it does not.
  [GAP: OPERATIONS.md only names `JOOBQUI_BOOT_WAIT_SECONDS` and "the existing PostgreSQL retry policy"; it gives neither
  the default, the messages, the Redis retry nor the exit status.]

| Date | Who | Outcome | Time taken (outage / recovery) | Second person |
|---|---|---|---|---|
| | | | | |

## Summary

| Section | Date | Who | Outcome | Time taken | Second person |
|---|---|---|---|---|---|
| 1 Backup and restore | | | | | |
| 2 Secret rotation | | | | | |
| 3 Identity key rotation | | | | | |
| 4 Revocation | | | | | |
| 5 Rollback | | | | | |
| 6 Failure injection | | | | | |

Post the table on issue #62.

## If something fails

Any step that fails becomes its own bug issue; correct `OPERATIONS.md` where the runbook was wrong.

| Symptom | Check |
|---|---|
| Server stops after the restore with "exists but its key is missing" | `joobqui.key` (or `JOOBQUI_BOOTSTRAP_KEY`) did not come back with the dump |
| Channels or second factors unreadable | `JOOBQUI_SECRETS_KEY` is not the one that sealed them; put the old key back |
| `serve` refuses after a key switch | The active `JOOBQUI_AUTH_KEY_ID` is not in the published public key ring |
| Revoked token still works | A second instance on another database, or a `JOOBQUI_API_TOKENS` token (remove its hash and restart) |
| Machine clients fail after `sessions-revoke-all` | Expected: every `authly_clients` row was revoked; make them again with `client-create` |

## Definition of done

All six sections have a results row with the outcome of a real run, every `[GAP]` is either closed in `OPERATIONS.md` or
filed as an issue, and a second person who did not write this runbook reproduces one step (the restore in section 1 or
the revocation in section 4) from the written instructions alone, and signs their name in its results row.
