---
description: Add and remove the admins of your portal organization, rename it, and read its audit trail.
---

# Manage admins and settings

*Control plane · JoobQUI*

## Organization admins

Every member of a portal organization is an admin of it: the **Organization admins** page lists them.

- **Add one**: enter the email of an existing, active portal account (the person signs up first) and save. A wrong or
  unknown email answers `422 account_not_found`.
- **Remove one**: their API tokens are deleted and their browser sessions end. The last admin cannot be removed
  (`409 last_admin_required`), and you cannot change your own membership (`409 self_membership_change`).

These changes are critical: each is written to the audit trail.

{% hint style="info" %}
The people who use your self-hosted console are not portal members. Their accounts and roles (viewer, operator, admin)
live on your own server: see [Configure RBAC, SSO and MFA](/docs/how-to/configure-rbac-sso-and-mfa).
{% endhint %}

## Settings

**Settings** shows the organization's name and slug. An admin can rename the organization (1 to 200 characters). If
someone else saved a change since you opened the page, saving answers `409 settings_changed`: reload and try again.

## Audit

**Audit** lists what was done in the organization, newest first, 25 at a time: the actor (`account:<id>`), the action
and its outcome. It records sign-up, changes to the admins, the settings and the access tokens, two-factor changes,
deployment registrations, key rotations and disables, and trial and developer Pro keys. Reading it needs the operator role
or higher.
