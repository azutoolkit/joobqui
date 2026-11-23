# Members, settings and audit

## Organization members

The **Members** page lists the people in a portal organization and their role. An admin manages them:

- **viewer**: reads the overview, deployments and licensing, the settings and its own access tokens, and can authorize
  a licensed server to use the portal sign-in;
- **operator**: also reads the audit trail;
- **admin**: also manages members, settings, access tokens, deployments and licensing.

- **Invite one**: enter an email and a role (`PUT /v1/tenant/access/:id`). An address that is not a member is mailed
  a one-use link, valid 7 days; the answer is `{"invited": true}` whether or not the address has an account, and
  nobody is added. The person joins with `POST /v1/invitations/accept` (the console's **Accept invitation**), signed
  in to the active, verified account that owns the address; another account gets `403
  invitation_for_another_account`, a used, revoked, replaced or expired link `404 invitation_not_found`. Open
  invitations: `GET /v1/tenant/invitations`; revoke one: `DELETE /v1/tenant/invitations/:id`. An organization can
  cause 50 invitation mails a day (`429 rate_limited`), and without `SMTP_HOST` inviting answers `503
  invitations_unavailable`. The table keeps the link's token as a SHA-256 hash (`organization_invitations`).
- **Change a role**: the same call with a member's email answers `{"invited": false}`. A role takes effect on the
  member's next request; a demoted member also loses its API tokens and browser sessions in the organization.
- **Operators** can still add an account without an invitation from the command line: `member-add ORG EMAIL USERNAME ROLE`.
- **Remove one**: their API tokens are deleted and their browser sessions end. You cannot change your own membership
  (`409 self_membership_change`), so an organization always keeps an admin.

These changes are critical: each is written to the audit trail with the member's account id and the roles
(`access.role:<id>:<old>-><new>`, `access.remove:<id>`), and invitations by their id, never the address
(`access.invite:<invitation>:<role>`, `access.invite_revoke:<invitation>`, `access.accept:<invitation>:<role>`).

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
deployment registrations, key rotations and disables, and trial Pro keys. Reading it needs the operator role
or higher.
