# Security policy

JoobQUI is the operator console of JoobQ job queues and workflows: it holds accounts, API tokens and access to job
data. If you find a vulnerability, please report it to us privately rather than in a public issue or pull request.

## Reporting a vulnerability

Write to **support@joobq.io** with the subject `Security`. The rules for testing under "Safe harbour" below apply to
every report.

Please do not open a public issue, pull request or discussion for a vulnerability, and do not post details anywhere
until we have fixed it or the disclosure date below has passed.

Include, as far as you can:

- what is affected (the server, an SDK) and its version or commit;
- the steps to reproduce it, or a proof of concept;
- what an attacker could do with it;
- how to reach you, and whether you want to be named when the fix is published.

Send no more personal data or secrets than are needed to show the problem. Never put a live credential in a report;
describe where it is and we will rotate it.

## Scope

In scope:

- the server (`joobqui-selfhosted`): its `/api/v1` API, the console it serves, the setup wizard and the
  command-line tasks;
- the SDKs in [`sdks/`](sdks/) (generated from `templates/sdks/`) and the SDK gateway they talk to.

Out of scope:

- the open-source job queue, [JoobQ](https://github.com/azutoolkit/joobq), which has its own policy in that repository;
- other people's deployments and accounts: test only your own deployment, never someone else's;
- denial of service, volumetric or load testing, and social engineering or physical attacks against our staff or
  customers;
- reports that rely on an already compromised administrator account, host, Redis or PostgreSQL;
- automated scanner output with no demonstrated impact, and missing hardening headers or settings with no exploit;
- a vulnerable third-party dependency with no path to it in our code (send the advisory and we will look at it anyway);
- third-party services we use (hosting, mail): report those to their vendors.
<!-- OWNER: confirm the scope lists. -->

## Safe harbour

If you act in good faith and follow this policy (no access to, change or destruction of other people's data, no
degrading anyone's deployment, no social engineering, stop and tell us when you reach data that is not yours), we will treat your research as authorized, we will not start legal action over it, and we will
work with you on a fix.
<!-- OWNER: confirm with counsel; this paragraph is a proposal, not a decision. -->

## What to expect

The timeline below is a proposal and not yet a promise.
<!-- OWNER: confirm or change every number in this list. The issue (#71) leaves the response time open, and nothing
else in the repository states one. -->

- We acknowledge your report within **3 business days**.
- We tell you whether we accept it, and our assessment of severity, within **10 business days**.
- We aim to fix confirmed issues within **90 days**, sooner for critical ones, and keep you updated about once a
  fortnight until then.
- We publish an advisory and release notes when a fix ships, and credit you if you want it. We do not currently run a
  bug bounty.
- Please give us the 90 days, or until the fix is released if that is earlier, before you disclose. If we need longer we
  will say why and agree a date with you; if a vulnerability is being exploited we may shorten it.

## Supported versions

Only the latest release is supported and receives security fixes; fixes ship in new releases only. Please check a report
against the latest release and the `master` branch before sending it. The same rule is in
[Supported versions](https://azutoolkit.org/docs/joobqui/operate/upgrading#supported-versions) in the documentation. Security fixes are
announced with their release in the [Changelog](CHANGELOG.md).
