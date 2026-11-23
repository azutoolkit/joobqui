# Access the portal

The portal is [app.joobq.io](https://app.joobq.io/ui/). Its pages are **Overview**, **Deployments & licensing**,
**Members**, **Audit**, **Security** and **Settings**.

::: info Portal members are not console users
The people on the portal's **Members** page manage the licence. The people who use your self-hosted console have
accounts on your own server: see [Accounts, SSO, 2FA, roles](/operate/access). Someone can be both: a member of the
organization can use **Sign in with JoobQ** on a connected server and gets the same role there.
:::

## Sign up

1. Open [app.joobq.io/ui/](https://app.joobq.io/ui/) and choose to sign up.
2. Give your email, a user name (3 to 100 characters), a password (12 to 72 bytes) and your organization's name, and tick the box that says you agree, on behalf of your organization, to the Terms of Service (including automatic renewal) and acknowledge the Privacy Policy. Without it no account is made.
3. Follow the verification link in the mail and enter the password you chose when you signed up. It is valid for 24 hours, and you cannot sign in before. (Someone who signed up with your address cannot be activated by your following the link: they chose a password you do not know. Ignore the mail, or use **Forgot password**, whose link also verifies the address.)

The sign-up form links the [Terms of Service](https://www.joobq.io/terms) and the [Privacy Policy](https://www.joobq.io/privacy): the box you tick is your agreement to the Terms and your acknowledgement of the Policy. The portal keeps when you ticked it and which version of the Terms it was (the version is the Terms' effective date), with the email and account; it keeps no IP address.

Signing up makes your account and a new organization with you as its admin. The organization has no licence yet:
[buy one](./manage.md#buy-a-licence).

Signing up with an email that already has an account answers exactly as a new address does (`202`, so the form cannot be used to find out who has an account); the owner of the account gets an email saying so, with a link to sign in.

## Sign in

Sign in with your email and password. With two-factor authentication on, the portal then asks for a code from your
authenticator app, or a recovery code.

- Five sign-in attempts for one email from one address within five minutes are refused (`429 rate_limited`). Another address is not affected by them; the same email from all addresses together is limited to 20 attempts in five minutes.
- A forgotten password: use the reset link on the sign-in form. The mailed link lasts 30 minutes.
- When your organization has its own single sign-on, a session opened through it works in that organization only.

## Organizations

An account can belong to several organizations. Choose one with the **Organization** switcher at the top of the
sidebar: every page then shows that organization's licence, servers, members and audit trail.

## Members and roles

An admin manages the people of the organization on the **Members** page.

| Role | Can |
|---|---|
| Viewer | Read the overview, the licence and the servers |
| Operator | Also read the audit trail |
| Admin | Also buy and change the licence, connect and disable servers, create enrollment tokens, manage members and settings |

- **Invite someone**: enter their email, pick the role and choose **Invite or update member**. The portal mails them
  a link that works once, for 7 days. They join only when they open it signed in with that address (they create an
  account with it first if they have none) and choose **Accept invitation**. The page answers the same whether or not
  the address has an account. Invitations not yet accepted are listed under **Open invitations**; **Revoke** ends a
  link, and inviting the same address again replaces the earlier link. An organization can send 50 invitations a day.
- **Change a member's role**: the same form with a member's email, or the role menu in the list. It takes effect at once.
- **Remove someone**: their sessions end and their access tokens are deleted.
- You cannot change your own membership, so an organization always keeps an admin.

Keep at least two admins: only an admin can approve a server, and approval is needed again whenever a server is
reconnected.

## Two-factor authentication

On the **Security** page:

1. Choose **Set up authenticator** and enter the setup key in your authenticator app.
2. Enter the app's six-digit code. The portal shows **10 recovery codes** once: store them. Each works once.

Turning two-factor off needs your password and a current code, and signs you out.

## Automation clients

For a script that calls the portal's API, an admin creates an **automation client** on the **Security** page, with
**Read** or **Read and operate** access. The portal shows its id and secret once. **Rotate secret** replaces the
secret; **Revoke** ends the client. A client acts for the admin who made it, who must stay a member. A client cannot
connect or re-key a server, approve a code, create an enrollment token or start the Pro trial: those need a person.

::: warning
These credentials open your organization's licence and servers. Keep them in a secret manager and revoke what you no
longer use.
:::

## What is recorded

The **Audit** page (operator or admin) lists what was done in the organization, newest first: sign-ups, changes to
members and roles, settings, two-factor changes, and every licence action described in
[Manage licences and servers](./manage.md#what-is-recorded).
