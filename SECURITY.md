# Security policy

JoobQUI handles licences, payments and the operator console of job queues. If you find a vulnerability, please report it
to us privately rather than in a public issue or pull request.

## Reporting a vulnerability

Write to **support@joobq.io** with the subject `Security`. This is the address the Terms and the
[Acceptable Use Policy](https://www.joobq.io/acceptable-use) give for security reports; the Policy also sets out the
rules for testing and reporting (Section 4), and they apply to every report.
<!-- OWNER: confirm the address. The site config (website/src/legal/legal-config.mjs, securityEmail) and the Terms use
support@joobq.io; website/LEGAL_REVIEW.md says security@joobq.io must exist. If you create that mailbox, change it here,
in security.txt and in legal-config.mjs together, and send a test message. -->

Please do not open a public issue, pull request or discussion for a vulnerability, and do not post details anywhere
until we have fixed it or the disclosure date below has passed.

Include, as far as you can:

- what is affected (the portal at `app.joobq.io`, the self-hosted server, an SDK, the website) and its version or commit;
- the steps to reproduce it, or a proof of concept;
- what an attacker could do with it;
- how to reach you, and whether you want to be named when the fix is published.

Send no more personal data or secrets than are needed to show the problem. Never put a live credential in a report;
describe where it is and we will rotate it.

## Scope

In scope:

- the portal and licence server at `app.joobq.io` (the control plane: accounts, organizations, billing, licensing);
- the self-hosted server (`joobqui-selfhosted`): its `/api/v1` API, the console it serves, the setup wizard and the
  command-line tasks;
- the SDKs in [`sdks/`](sdks/) (generated from `templates/sdks/`) and the SDK gateway they talk to;
- the website at `www.joobq.io`.

Out of scope:

- the open-source job queue, [JoobQ](https://github.com/azutoolkit/joobq), which has its own policy in that repository;
- other customers' deployments and accounts: test only your own self-hosted deployment (Section 2.4 and Section 4 of the
  Acceptable Use Policy), never someone else's or the production portal beyond what is needed to show the problem;
- denial of service, volumetric or load testing, and social engineering or physical attacks against our staff or
  customers;
- reports that rely on an already compromised administrator account, host, Redis or PostgreSQL;
- automated scanner output with no demonstrated impact, and missing hardening headers or settings with no exploit;
- a vulnerable third-party dependency with no path to it in our code (send the advisory and we will look at it anyway);
- third-party services we use (payment, mail, hosting): report those to their vendors.
<!-- OWNER: confirm the scope lists, in particular whether JoobQ Pro and the website are in scope for reports. -->

## Safe harbour

If you act in good faith and follow this policy and Section 4 of the Acceptable Use Policy (no access to, change or
destruction of other people's data, no degrading the service, no social engineering, stop and tell us when you reach
data that is not yours), we will treat your research as authorized, we will not start legal action over it, and we will
work with you on a fix.
<!-- OWNER: confirm with counsel. The Acceptable Use Policy (website/src/legal/acceptable-use-policy.md, Section 4)
still has a PLACEHOLDER for whether to publish a safe-harbour statement; this paragraph is a proposal, not a decision. -->

## What to expect

The timeline below is a proposal and not yet a promise.
<!-- OWNER: confirm or change every number in this list. The issue (#71) and the Acceptable Use Policy leave the
response time open, and nothing else in the repository states one. -->

- We acknowledge your report within **3 business days**.
- We tell you whether we accept it, and our assessment of severity, within **10 business days**.
- We aim to fix confirmed issues within **90 days**, sooner for critical ones, and keep you updated about once a
  fortnight until then.
- We publish an advisory and release notes when a fix ships, and credit you if you want it. We do not currently run a
  bug bounty.
- Please give us the 90 days, or until the fix is released if that is earlier, before you disclose. If we need longer we
  will say why and agree a date with you; if a vulnerability is being exploited we may shorten it.

## Supported versions

We fix security issues in the latest release. Please check a report against the latest release and the `master` branch
before sending it.
<!-- OWNER: confirm. Which older releases, if any, get security fixes and for how long is not decided yet: it is tracked
in https://github.com/azutoolkit/joobqui/issues/79 (a supported-versions policy for SECURITY.md, the upgrading page and
Terms Section 3.4). Do not copy it here: when #79 settles it, make this section point at the same text. -->
The wider policy (how long older releases are supported, and how customers hear about a security fix) is being settled
in [#79](https://github.com/azutoolkit/joobqui/issues/79) and will be linked from here.

## Contact file

`https://www.joobq.io/.well-known/security.txt` lists the same contact (RFC 9116).
