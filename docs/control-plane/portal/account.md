# Account and organization

## Sign up

Open **[app.joobq.io/ui/](https://app.joobq.io/ui/)** and choose to sign up (the pricing cards on the website open the
form with their plan chosen). Give your email, a user name (3 to 100 characters), a password (12 to 72 bytes) and your
organization's name (1 to 200 characters).

Signing up makes your account and a new organization, with you as its admin, and mails you a verification link, valid
for 24 hours. You cannot sign in until you have followed it and entered the password you chose when you signed up
(a stranger who signed up with your address cannot be activated by your following the link; a reset link also verifies it). The new organization has no licence yet: buy one on
**Deployments & licensing** ([Licences and deployments](./deployments.md)).

::: info
Self-service sign-up can be closed by the portal (then the form answers `403 sign_up_closed`). An email that already has
an account answers `202` like a new address does, and mails its owner that the account exists: sign in instead, or reset the password. Mail is sent after the answer, so the answer's timing does not tell either.
:::

## Sign in

Sign in with your email and password. With two-factor authentication on, the portal then asks for a code from your
authenticator app or a recovery code (the challenge lasts 5 minutes and allows 5 tries). Five failed sign-ins for one
email within five minutes are refused with `429 rate_limited`.

The portal may also offer single sign-on with your organization's own OpenID Connect provider: the portal's operator
attaches a provider to an organization; there is no self-service setting for it.

A forgotten password: use the reset link on the sign-in form. The link it mails lasts 30 minutes.

## Choose an organization

An account can belong to several organizations. Choose the one to work in with the **Organization** switcher at the top
of the sidebar; every page shows that organization's licences, deployments, admins and audit trail.

## Next steps

- [Licences and deployments](./deployments.md)
- [Portal security](./security.md): turn on two-factor authentication.
