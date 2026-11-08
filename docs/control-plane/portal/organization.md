# Members, settings and audit

## Organization members

The **Members** page lists the people in a portal organization and their role. An admin manages them:

- **viewer**: reads the overview, deployments and licensing, the settings and its own access tokens, and can authorize
  a licensed server to use the portal sign-in;
- **operator**: also reads the audit trail;
- **admin**: also manages members, settings, access tokens, deployments and licensing.

- **Add one or change a role**: enter the email of an existing, active portal account (the person signs up first),
  pick the role and save. A wrong or unknown email answers `422 account_not_found`. A role takes effect on the member's
  next request; a demoted member also loses its API tokens and browser sessions in the organization.
- **Remove one**: their API tokens are deleted and their browser sessions end. You cannot change your own membership
  (`409 self_membership_change`), so an organization always keeps an admin.

These changes are critical: each is written to the audit trail with the member's account id and the roles
(`access.add:<id>:<role>`, `access.role:<id>:<old>-><new>`, `access.remove:<id>`).

::: info
The people who use your self-hosted console are not portal members. Their accounts and roles (viewer, operator, admin)
live on your own server: see [Accounts, SSO, 2FA, roles](../../site/operate/access.md).
:::

## Settings

**Settings** shows the organization's name and slug. An admin can rename the organization (1 to 200 characters). If
someone else saved a change since you opened the page, saving answers `409 settings_changed`: reload and try again.

## Audit

**Audit** lists what was done in the organization, newest first, 25 at a time: the actor (`account:<id>`), the action
and its outcome. It records sign-up, changes to members and roles, the settings and the access tokens, two-factor changes,
deployment registrations, key rotations and disables, and trial and developer Pro keys. Reading it needs the operator role
or higher.
