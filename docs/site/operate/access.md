# Accounts, SSO, 2FA, roles

<Screenshot name="access" alt="The console's Access page: the accounts with their role, status and Reset 2FA and Deactivate buttons, and the API tokens with their role, expiry and last use." caption="The Access page: accounts, roles and API tokens (mock data; example.com addresses)." />

## Roles

`viewer` reads; `operator` also changes queues, jobs, dead letters, workflows and schedules; `admin` also manages
access (users, tokens, notification channels, the audit log, workflow schedules' definitions, search attribute names,
worker builds). The table of every route and its role is [Roles and permissions](/reference/roles).

## Accounts and sign-up

- Members of the organization the server is connected to can use **Sign in with JoobQ** on the login page; their role
  on the server is their portal role (viewer, operator or admin).
- Local accounts keep working beside it. Their sign-in is by email (`POST /api/v1/session {user, password}`); emails are
  stored trimmed and lower-cased.
- A password needs 8 or more characters (at most 72 bytes) with upper and lower case letters, a digit and a special
  character; a username is 3 to 30 letters, digits or underscores.
- `JOOBQUI_SIGNUP` decides who may sign up through the API: `closed` (default, `403 sign_up_closed`), `invite` (a one-use
  code from `invites:create`, `403 invite_required` without one) or `open` (anyone, as a viewer). Under `open` and
  `invite` sign-up attempts are rate-limited per client. Behind a reverse proxy set `JOOBQUI_CLIENT_IP_HEADER` to the
  header your proxy sets to the caller's address, or every visitor counts as one client.
- Repeated failed sign-ins are rate-limited: further attempts get `429 rate_limited` with `Retry-After`.
- Command-line tasks change accounts directly: `accounts:create`, `accounts:role` (ends the account's sessions),
  `accounts:erase EMAIL --yes`, `accounts:mfa:reset`. See [Command line](/reference/cli).

## API tokens

- **Console tokens** (Access page, admin): shown once, kept as a SHA-256 hash, with a role and an expiry; revoking one works
  at once. Creating or revoking tokens and changing users needs a console session (`403 session_required` for a token).
- **Environment tokens**: `JOOBQUI_API_TOKENS` lists SHA-256 hashes (`echo -n "$TOKEN" | shasum -a 256`), each optionally
  `:viewer`, `:operator` (the default) or `:admin`. They belong to no account, so they cannot create tokens or change
  users (`403 env_token_admin`) unless the token is an admin one and `JOOBQUI_ALLOW_ENV_TOKEN_ADMIN=true`. Leave that
  off: what such a token creates cannot be revoked through an account.
- **The SDK token** (**Settings → Security**, or `JOOBQUI_SDK_TOKEN`) is separate: it is accepted on `/api/v1/sdk/*`
  only. Saved in the console it applies within seconds; rotating it means restarting the workers with the new value.
  **Oldest SDK served** (`JOOBQUI_SDK_MIN_VERSION`, `X.Y.Z`, empty by default) refuses SDKs that name an older version
  with `426 sdk_too_old`; SDKs that send no version are still served. Upgrade or drain the workers before you raise it:
  a refused worker cannot complete, fail or heartbeat its tasks, so they expire and run again. Raise it only on a minor release.

## Two-factor authentication

TOTP with recovery codes. Set it up on the console's **Settings → Sign-in & SSO** page (**Roles that need two-factor**,
`JOOBQUI_MFA_REQUIRED_ROLES`; the variable still works and then shows there as set by the environment). The roles listed
(for example `admin,operator`) enrol at their next
sign-in; until they have, they can do nothing else (`403 mfa_enrolment_required`). A right password for an account with a
second factor answers `401 mfa_required` with a challenge, finished by `POST /api/v1/session/mfa`. In production the
second factor needs `JOOBQUI_SECRETS_KEY`, which the setup page generates (`503 secrets_key_required` without one). A lost phone:
`./joobqui accounts:mfa:reset EMAIL` (ends the account's sessions and revokes its tokens).

## Single sign-on (OpenID Connect)

Single sign-on is part of the Enterprise plan. Two-factor authentication, roles and local accounts are in every plan.

Configure it on the console's **Settings → Sign-in & SSO** page: the issuer, the client id and secret the provider gave
you, and the options below. Each field is also an environment variable (`JOOBQUI_OIDC_*`); one set in the environment
wins and shows there as set by the environment. The issuer, the client id, the client secret and the public address
(`JOOBQUI_PUBLIC_URL`, saved by the setup page) are needed together: the console refuses to save an incomplete set, and
set in the environment an incomplete set stops the server, naming the missing one. Register `JOOBQUI_PUBLIC_URL/api/v1/auth/oidc/callback` at the provider. The ID
token must be signed RS256 or ES256 and carry a true `email_verified`.

- **Roles** come from the groups claim (`JOOBQUI_OIDC_GROUPS_CLAIM`, default `groups`) through `JOOBQUI_OIDC_ROLE_MAP`, for
  example `admins=admin,ops=operator,*=viewer`: the highest role wins, `*` is everyone else, no match and no `*` is a
  refusal. The role is re-read at every sign-in, unless an admin set it by hand (it is then locked) or the token has no
  groups claim.
- **First sign-in** makes an account (`JOOBQUI_OIDC_AUTO_CREATE`, on by default). An existing account with the same email is
  linked only with `JOOBQUI_OIDC_LINK_BY_EMAIL=true`, which replaces its password, drops its second factor and revokes its
  tokens and sessions.
- `JOOBQUI_OIDC_ONLY=true` keeps passwords for admins only. A role in `JOOBQUI_MFA_REQUIRED_ROLES` still enrols a local
  factor unless `JOOBQUI_MFA_SSO_EXEMPT=true`.
- Single sign-on needs the **Enterprise plan**. On any other licence it answers `402 sso_upgrade_required`
  (`license:status` shows `sso_allowed`).
