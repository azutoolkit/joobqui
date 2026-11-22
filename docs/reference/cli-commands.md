---
description: >-
  The joobqui-selfhosted binary: how it runs (server, --worker) and every
  command-line task it accepts.
icon: terminal
layout:
  title:
    visible: true
  description:
    visible: true
  tableOfContents:
    visible: true
  outline:
    visible: true
  pagination:
    visible: true
---

# CLI commands and host binaries

*Reference · JoobQUI*

Self-hosted JoobQUI is one binary, `joobqui-selfhosted` (built from `src/self_hosted.cr`; in the container image `./joobqui` is the same file). JoobQ itself ships no CLI; the Azu CLI's `azu jobs:*` commands are documented with the Azu CLI ([`azu jobs`](https://github.com/azutoolkit/azu_cli/blob/master/docs/command-reference/azu-jobs.md)).

## How it runs

| Invocation | What it does |
| --- | --- |
| `joobqui-selfhosted` | Web server: console under `/ui/`, `/api/v1`, `/metrics`, the SDK gateway `/api/v1/sdk/*`, `/joobq/health/check` |
| `joobqui-selfhosted --worker` | Starts the configured JoobQ queues and the YAML schedules; serves no HTTP |
| `joobqui-selfhosted migrate` | Applies the database migrations |
| `joobqui-selfhosted doctor` | Prints JSON with `status`, `database`, `redis`, `session`, `license` |
| `joobqui-selfhosted version` | Prints JSON with the JoobQUI and Crystal versions and the mode |

## Tasks

Run instead of the server, with the server's environment. Any first argument shaped like `task:name` that is not below is refused.

| Task | Effect |
| --- | --- |
| `accounts:create EMAIL USERNAME [--role ROLE]` | Creates an account; the password comes from `JOOBQUI_ACCOUNT_PASSWORD` or is asked for. Default role: admin for the first account, operator after |
| `accounts:role EMAIL ROLE` | Changes a role; the account's sessions end |
| `accounts:erase EMAIL --yes` | Erases an account for good: deactivates it, ends its sessions, revokes its tokens, replaces its email and username with `erased-<id>@invalid`; refused for the last active admin |
| `accounts:mfa:reset EMAIL` | Removes two-factor authentication, ends the account's sessions and revokes its tokens |
| `invites:create [DAYS] [--role ROLE]` | Prints a one-use sign-up invite code valid for DAYS (1 to 365, default 7); role default viewer |
| `keyspace:migrate [--queue NAME]... [--all-found] [--leave-unnamed] [--dry-run] [--ignore-leases]` | Moves a Redis from before JoobQ 0.8 to its `joobq:v1:` keys; stop the server, the SDK workers and every JoobQ worker first. `--dry-run` lists what would move and moves nothing. A list is moved as a queue only if the configuration names it, `--queue` names it, or `--all-found` is given (a list nobody named is never renamed: with none of `--queue`, `--all-found` and `--leave-unnamed` the run moves nothing and exits 1 when it finds some; `--leave-unnamed` leaves them with a warning). Refused while a JoobQ worker has a heartbeat or an SDK task lease has not expired (`--ignore-leases` when the SDK workers are gone; expired leases are fine). It cannot see the server, the SDK workers or the Pro workers: stop them first; audited as `keyspace.migrate`. See [Upgrading](https://www.joobq.io/docs/operate/upgrading#moving-to-joobq-0-8) |
| `license:status` | The active licence tier, seat usage and expiry |
| `license:refresh` | An immediate licence heartbeat; stores the renewed licence |
| `sdk:openapi [OUTPUT_PATH]` | Writes the SDK gateway's OpenAPI 3.1 document (default `openapi/joobq-sdk.openapi.json`) |
| `sdk:generate [--lang LANG]` | Renders the nine SDKs from `templates/sdks` into `sdks/` |

## See also

- [Deploy self-hosted JoobQUI](../how-to/deploy-licensed-self-hosted.md)
- [Configuration and environment variables](configuration-and-env-vars.md)
