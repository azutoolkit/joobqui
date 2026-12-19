# Runbook: pre-cutover recovery drill

**Purpose:** prove before cutover (issue #62) that we can restore, rotate, revoke, roll back and survive a dependency
outage using only the written instructions. Every step is run against a staging copy, never production.

**Who:** an operator of the staging server. **Time:** about half a day.
**Related:** `OPERATIONS.md` ("Backup and restore", "Rotating secrets", "Incident checklist", "Migrations"),
`docs/site/operate/upgrading.md`.

**Preconditions (check before every section):** `APP` and `DATABASE_URL` name staging hosts by hostname (read them
out loud: no production host, no production database); Redis is a throwaway instance used by nothing else; a fresh dump
from section 1 exists. Steps marked **WARNING** destroy or replace state: run them only after that check.

Tick each box as you go and time each step (`time <command>`, or the clock for console steps). There is no RTO target
to pass or fail against: record the times so one can be set. Stop at the first failure and file it. `[GAP: ...]` marks
a step or expected result that `OPERATIONS.md` does not give: do it, write down what you saw, add it to `OPERATIONS.md`.

Variables used below: `APP` (the staging base URL), `DATABASE_URL` (staging), `ADMIN_URL` (a superuser connection
to the staging PostgreSQL server), `RESTORE_URL` (built in section 1), `JOOBQUI_DATA_DIR` (the `/data` volume). The
binary is `./joobqui-selfhosted`.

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
  copy holds the same Redis connection, so two servers would work on one Redis). Then:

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
  `{"status":…,"database":…,"redis":…,"session":…}` (`src/cli/self_hosted_cli.cr`); `"status":"ok"` and exit 0
  when all three are true, else `"degraded"` and exit 1. `session` checks that `SESSION_SECRET` in the process is at least 32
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
  dump (`accounts:erase EMAIL --yes`); `GET $APP/api/v1/capabilities` answers `200`; `doctor` prints `"status":"ok"`;
  the console's Workers page lists the workers once they are restarted.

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

## 3. Revocation

**Purpose:** a revoked token and an ended session stop working inside the documented window, with audit rows.
**Preconditions:** `TOKEN` (made in the console), an admin console session and a second account,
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

| Date | Who | Outcome | Time taken (token / session) | Second person |
|---|---|---|---|---|
| | | | | |

## 4. Rollback

**Purpose:** a deploy can be undone to the previous image, and the migrations that cannot be undone are known.
**Preconditions:** staging pinned to an immutable tag (`:vX.Y.Z` or `:sha-<12 characters>`, `JOOBQUI_SELF_HOSTED_IMAGE`);
a dump from section 1 taken just before.

- [ ] **Record** the running tag and `SELECT count(*) FROM cql_schema_migrations` on the database.
- [ ] **Deploy the new build. WARNING: migrations change the staging schema.** They run at start. Check
  `./joobqui-selfhosted doctor` and the console's Workers page.
- [ ] **Roll back:** start the previous image tag again. Per `docs/site/operate/upgrading.md` the server never undoes a
  migration: if the older version cannot run on the newer schema, restore the dump (section 1).
  [GAP: OPERATIONS.md has no rollback section: it does not say which migrations are backward compatible or how to tell
  whether the previous image runs on the new schema. Its "Migrations" section only warns that `down` drops
  columns and tables with their data: never run it on staging data you need.]

| Date | Who | Outcome | Time taken (deploy / rollback) | Second person |
|---|---|---|---|---|
| | | | | |

## 5. Failure injection

**Purpose:** the app reports a dependency outage and comes back when it returns.
**Preconditions:** a staging stack you may stop, and light traffic running: `while sleep 1; do curl -s -o /dev/null -w
'%{http_code}\n' -H "Authorization: Bearer $TOKEN" $APP/api/v1/queues; done`. Use `./joobqui-selfhosted doctor` as the
readiness probe throughout (`"status":"degraded"`, exit 1, with `"redis":false` or `"database":false`).

- [ ] **Stop Redis for two minutes. WARNING: staging's throwaway Redis only.** Record the codes. `/api/v1` answers `503`
  `unavailable` for a `Redis::Error`. Probe: `doctor`, `curl -i $APP/readyz` (expect `503` naming the failing check,
  `OPERATIONS.md`, "Health probes") and `curl -i $APP/joobq/health/check`.
  [GAP: OPERATIONS.md does not say what `/joobq/health/check` reports while Redis or PostgreSQL is down;
  the library handler (`lib/joobq/src/joobq/api_server.cr`) returns a fixed `{"status":"OK"}`, so expect it NOT to report
  the outage: file that as a finding.]
- [ ] **Start Redis** and watch the traffic without restarting the app. Expect the `200`s to return.
  [GAP: OPERATIONS.md ("Recovery after losing Redis") says to restart instances and workers after Redis returns, and not
  whether the app recovers by itself: record whether a restart was needed.]
- [ ] **Stop PostgreSQL for two minutes under traffic. WARNING: staging only.** `/readyz` answers `503` while
  `/healthz` stays `200`. Record the codes and `doctor`, then start PostgreSQL and record whether the `200`s return
  without a restart. [GAP: OPERATIONS.md does not describe the API's behaviour while PostgreSQL is down, or the
  recovery.]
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
| 3 Revocation | | | | | |
| 4 Rollback | | | | | |
| 5 Failure injection | | | | | |

Post the table on issue #62.

## If something fails

Any step that fails becomes its own bug issue; correct `OPERATIONS.md` where the runbook was wrong.

| Symptom | Check |
|---|---|
| Server stops after the restore with "exists but its key is missing" | `joobqui.key` (or `JOOBQUI_BOOTSTRAP_KEY`) did not come back with the dump |
| Channels or second factors unreadable | `JOOBQUI_SECRETS_KEY` is not the one that sealed them; put the old key back |
| Revoked token still works | A second instance on another database, or a `JOOBQUI_API_TOKENS` token (remove its hash and restart) |

## Definition of done

All five sections have a results row with the outcome of a real run, every `[GAP]` is either closed in `OPERATIONS.md` or
filed as an issue, and a second person who did not write this runbook reproduces one step (the restore in section 1 or
the revocation in section 3) from the written instructions alone, and signs their name in its results row.
