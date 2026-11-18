# Legal pages: review checklist for counsel

Status: **draft, pending legal review**. Every page shows the draft banner, is `noindex` and stays out of the sitemap while `legalConfig.reviewed` is `false` (`src/legal/legal-config.mjs`). The texts are working drafts written from the code, for counsel to review and complete; they are not legal advice. Issue: azutoolkit/joobqui#88.

## Before publishing

1. PR #89 (Pro and Enterprise plans, extra deployments) has merged, so the code now matches the offer the Terms and License Agreement describe. Re-read Terms 2.3 and 4 against the plan limits in `src/services/licensing/` once more before publishing.
2. Fill the company facts in `src/legal/legal-config.mjs` that are still placeholders: DMCA designated agent (registered with the U.S. Copyright Office), registered mailing address, effective date.
3. Resolve every `[PLACEHOLDER: ...]` listed below (counsel and owner decisions). `pnpm check:legal` lists them.
4. Settle the open owner decisions at the end of this file (licence files of the other repositories, IP assignment, data-subject request procedure, mailboxes).
5. Have counsel review each document, then set `reviewed: true` in `legalConfig`. The build then fails while any placeholder remains or the draft banner is still shown, and the pages enter the sitemap and lose `noindex`.
6. After the first deploy confirm the canonical address has no trailing slash on the host (`curl -I https://www.joobq.io/terms`, expect 200, not a redirect to `/terms/`).
7. Update the date `lastUpdated` in `legal-config.mjs` whenever a text changes.

## Facts supplied by the owner

- Legal entity `JoobQ, LLC`, a New Jersey limited liability company; governing state New Jersey.
- Contact, privacy, support, billing, security, abuse and DMCA mail all go to `support@joobq.io`.
- JoobQUI and joobq-pro are proprietary; only the `joobq` repository (JoobQ OSS) and the SDK packages are MIT.

## Files created and modified

Against the commit this branch was cut from (`964d7b4f`), in this repository:

- modified: `LICENSE`
- modified: `OPERATIONS.md`
- modified: `README.md`
- modified: `docs/control-plane/go-live.md`
- modified: `docs/site/licensing/access.md`
- modified: `frontend/console-e2e/onboarding.spec.ts`
- modified: `frontend/console/app.vue`
- created: `frontend/console/utils/legal.ts`
- created: `frontend/tests/console-legal.test.ts`
- modified: `shard.yml`
- modified: `website/MAINTAINING.md`
- modified: `website/astro.config.mjs`
- modified: `website/package.json`
- created: `website/scripts/check-legal.mjs`
- created: `website/src/components/LegalLayout.astro`
- modified: `website/src/data/site.config.ts`
- modified: `website/src/layouts/BaseLayout.astro`
- created: `website/src/legal/acceptable-use-policy.md`
- created: `website/src/legal/cookie-policy.md`
- created: `website/src/legal/data-processing-addendum.md`
- created: `website/src/legal/dmca-policy.md`
- created: `website/src/legal/docs.json`
- created: `website/src/legal/index.ts`
- created: `website/src/legal/legal-config.mjs`
- created: `website/src/legal/license-agreement.md`
- created: `website/src/legal/privacy-policy.md`
- created: `website/src/legal/terms-of-service.md`
- created: `website/src/lib/remark-legal-tokens.mjs`
- created: `website/src/pages/[doc].astro`
- deleted: `website/src/pages/privacy.astro`
- created: `website/src/pages/robots.txt.ts`
- created: `website/src/pages/sitemap.xml.ts`
- deleted: `website/src/pages/terms.astro`

In the `joobq-pro` repository (branch `claude/zen-maxwell-52li42`): `LICENSE` replaced by a proprietary notice, `shard.yml` `license: Proprietary`.

## Placeholders to finalize

### `acceptable-use-policy.md` (2)

- line 48: counsel to confirm, as for the corresponding bullets of Section 4.2 of the License Agreement, which go beyond Section 5.4 of the Terms: forged or reused licenses, copied deployments, and development builds in production.
- line 105: owner and counsel to decide whether to commit to an acknowledgement and fix time, to publish a safe-harbor statement for good-faith research that follows this Section, whether to offer a bug bounty or credit, and whether to publish an encryption key or a security.txt file.

### `cookie-policy.md` (5)

- line 36: confirm with the hosting provider, Render Services, Inc., whether its load balancers or proxies set any technical cookie on `app.joobq.io` or `joobq.io`; none is set by our own code.
- line 103: confirm that this statement is still true before publication, and that no tag manager, chat widget, error-monitoring script or similar service has been added to the Sites or the Portal.
- line 111: list the Stripe cookies and storage items that checkout and the customer portal set today, their purposes and durations, and the link to Stripe's cookie notice; the code shows only the redirect to those two hosts.
- line 137: counsel to confirm for each jurisdiction in which the Sites and the Portal are offered (including the EEA, the United Kingdom and California) that no consent banner is needed for the strictly necessary cookies and for each preference item listed in Sections 2 to 5, and whether the `joobqui.plan` item and the filters in `joobqui.scope.*` are to be treated as strictly necessary or as functional items.
- line 145: counsel to decide whether to commit to updating this policy before any such item is added, together with the consent position in Section 9.

### `data-processing-addendum.md` (31)

- line 21: counsel to decide whether the liability cap in Section 6.4 of the Terms applies in full to this DPA, as the draft says, or whether data-protection liability gets its own cap or an exception in Section 6.5 of the Terms; customers' counsel commonly challenge this. Section 1.5 of the Terms does not list the DPA in its order of precedence yet, and neither does the entire-agreement clause in Section 10 of the Terms; see Section 12.1.
- line 29: counsel to confirm that the Standard Contractual Clauses for transfers of this data from a customer in the EEA or the United Kingdom to us are Module One (controller to controller), and whether a transfer exists at all when the individual enters the data in the Portal directly.
- line 35: counsel to confirm this narrower use, or to align Section 3.6 of the Terms and this item.
- line 38: owner and counsel to decide whether item 2 is processing on the Customer's behalf, as the draft says, or whether the Privacy Policy position (we are the controller of Portal account data, Section 1.2(a) and the controller statement in its introduction) means that the only processor activity is item 1. If it is only item 1, Section 3 is shorter and the DPA is correspondingly narrow. Sections 2.1 and 2.2 must be reconciled together by counsel, and the "Our role" paragraph of the Privacy Policy kept in step with them.
- line 60: counsel to confirm that no special-category data is processed.
- line 62: the hosting provider's region for backups.
- line 74: owner to confirm that staff and contractors are bound by a written duty of confidentiality, or drop that part of this sentence; the Privacy Policy does not state it.
- line 78: owner and counsel to decide whether to attach a fuller security annex (for example encryption at rest at the hosting provider, backups, vulnerability management, staff training, incident response); the text above is limited to the measures the Privacy Policy already states, and nothing more should be promised than is in place.
- line 82: how quickly we will forward and help, for example within a set number of business days.
- line 100: owner to confirm that each Subprocessor's contract imposes data-protection obligations that are in substance the same as those in this DPA, as GDPR Article 28(4) requires, before this is promised.
- line 110: email provider
- line 110: whether the provider handles any Customer Personal Data, for example the notices we send to your organization's administrators
- line 111: any other provider added later, such as error monitoring or a support desk
- line 111: function
- line 111: data
- line 111: whether it is involved
- line 115: notice period, for example 30 days
- line 115: objection period, for example 14 days
- line 115: whether an objecting customer gets a refund of prepaid fees for the unused period; Section 4.4 of the Terms says no refunds, except as the law requires or we choose.
- line 121: number of hours, counted from when we become aware of the Security Incident
- line 135: confirm each provider's current certification, as Section 3 of the Privacy Policy also says
- line 139: counsel to confirm the module choices and complete the SCC options: the docking clause (Clause 7), the form of authorization for Subprocessors (Clause 9, which should match Section 6.3), the redress option (Clause 11), the governing law (Clause 17, a law of an EU member state) and the courts (Clause 18), the competent supervisory authority, the annexes (parties, description of the transfer taken from Section 3, security measures from Section 4.3 and the Subprocessor list from Section 6.2), the tables and the ending option of the UK Addendum, and whether the Swiss addendum terms are to be included.
- line 143: owner to confirm whether each Subprocessor is required to use a transfer mechanism.
- line 143: counsel to decide what to commit to about requests from public authorities for Customer Personal Data (notice to you, challenge, minimum disclosure), as Clause 15 of the SCCs requires where they apply; Section 3 of the Privacy Policy says only that we may disclose information where the law requires it.
- line 149: the deadline for completing deletion after closure (for example 30 days), the form of an export, the backup retention period of the hosting provider and the closure procedure; these must match Section 4.1 of the Privacy Policy, which has the same open points.
- line 155: owner and counsel to decide how audits work: whether we offer third-party audit reports or certifications (none are claimed here), how often and on what notice you may audit or ask for a questionnaire, how it is kept confidential and who bears the cost; supervisory authorities' audit rights stay unaffected.
- line 169: counsel to decide whether this DPA applies automatically as part of the Terms, with the SCCs incorporated by reference, once a Customer accepts the Terms, or only once a signed copy is returned. Sections 1.4 and 11 depend on this decision. If it applies automatically, Sections 1.5 and 10 (entire agreement) of the Terms must list it.
- line 173: the signing mechanism: for example a pre-signed PDF at a stated address that the customer countersigns, or an e-signature request sent by us; who signs for JoobQ; and the time in which we will return it.
- line 192: name and email, if one is appointed
- line 193: name and address, if required
- line 194: name and address, if required

### `dmca-policy.md` (8)

- line 7: counsel to decide whether this Policy is incorporated into the Terms, as the AUP is; Sections 1.5 and 10 of the Terms do not list it yet. Also decide the precedence rule: the draft of Section 6.1 would let this Policy apply to the procedure for copyright notices where it conflicts with the AUP or the Terms, while Section 1.4 of the AUP says the Terms control.
- line 16: owner to confirm the token and client name fields
- line 21: owner to confirm that no upload, publishing or public-profile feature exists or is planned for the Portal, the license server or the Sites, and that nothing in the Portal is visible to people outside the customer's organization; if one is added, this Section and Section 3 must be revisited.
- line 41: telephone number of the designated agent
- line 47: the designated agent must be registered with the U.S. Copyright Office's DMCA Designated Agent Directory under 17 U.S.C. 512(c)(2) (name, address, telephone number and email address), the registration must be renewed every three years, and the details on this page must match it exactly; a service provider that has not designated an agent in this way can lose the safe harbor. Owner and counsel: register the agent and the mailbox before this page is published, and replace the agent name, address and telephone number above.
- line 80: how long we keep notices, counter-notices and our correspondence about them, and whether we share notices with a public transparency database.
- line 101: counsel to confirm what counts as a "business day" for this Section, for example Monday to Friday except U.S. federal holidays, and which time zone applies.
- line 115: owner and counsel to decide how the notices we accept are recorded for each account, since the Portal has no tooling for it, and whether a notice counts only when it has not been withdrawn and the material has not been restored after a valid counter-notice. Also decide what counts as a repeat infringer, for example the number of accepted notices, within what period, that triggers termination; no number is set here, and none should be published that our practice does not follow.

### `license-agreement.md` (20)

- line 17: which document controls if this Agreement and the Terms conflict about the scope of the license; draft position: this Agreement controls on the scope of the license and on how it is checked, and the Terms control on everything else. Section 1.5 of the Terms refers to this placeholder.
- line 17: how customers who received `joobq-pro` under its earlier end-user license agreement (licensor "Azu Toolkit", "Source URL" delivery, Organization, Limited Enterprise, Site and Appliance license types, an audit right in its Section 11.2 and a price cap on liability) move to this Agreement, and which document controls for them until they do.
- line 29: how JoobQ Pro is delivered to customers, for example read access to a private repository, or the "Source URL" delivery model of the earlier `joobq-pro` end-user license agreement.
- line 31: license of the documentation, for example whether it may be quoted or republished.
- line 41: URL of the third-party notices page, and whether the notices also ship inside the Docker image
- line 60: owner to confirm how joined workers count; Section 2.3 of the Terms does not say
- line 64: whether your affiliates and your contractors may use the Licensed Software on your behalf, and whether the license may be transferred to a successor; the Terms allow assignment only as stated in their Section 10.
- line 68: whether trial or evaluation licenses are offered, their length and limits; the Terms describe only paid tiers.
- line 93: counsel to confirm; this restriction goes beyond Section 5.4 of the Terms
- line 94: counsel to confirm; this restriction goes beyond Section 5.4 of the Terms
- line 95: counsel to confirm; this restriction goes beyond Section 5.4 of the Terms
- line 100: whether you may publish benchmark or performance results about the Licensed Software; the Terms say nothing about it.
- line 108: counsel to confirm whether a breach of this Section 4, including the parts that go beyond Section 5.4 of the Terms, counts as a breach of Section 5.4 of the Terms for the uncapped liability of Section 6.5, the indemnity of Section 6.6(c) and the immediate termination of Section 8 of the Terms; draft position: it does.
- line 159: supported releases, for example the previous minor release
- line 203: whether you must keep records of the deployments and instances you run, and tell us of use beyond your license, for counsel and the owner to decide; the Terms impose no such duty.
- line 207: whether we may also audit your use by request, by whom, how often, at whose cost, and what follows if an audit shows use beyond your license, for counsel and the owner to decide; the Terms contain no audit clause.
- line 211: charges owed for past use beyond the license, for example the fees for the extra deployments for the period of use.
- line 229: counsel to confirm; Section 10 of the Terms states the compliance duty and the restricted-party representation but no download restriction
- line 229: export classification of the Licensed Software, for example an ECCN, and any license exception relied on.
- line 235: counsel to confirm the U.S. government end user clause.

### `privacy-policy.md` (18)

- line 13: and the administration of its members, for counsel to confirm
- line 62: confirm that the Sites still use no advertising cookies, no cross-site tracking and no third-party analytics; if analytics are added, update this section.
- line 76: if marketing emails are ever sent, add an opt-in and an unsubscribe link here.
- line 103: email provider
- line 104: any other provider added later, such as error monitoring or a support desk
- line 104: function
- line 104: data
- line 108: confirm with the providers' current transfer mechanisms.
- line 116: retention period for usage reports and the audit trail; today the Portal keeps them until they are deleted by hand
- line 118: closure procedure and timeline. Today the Portal has no self-service account deletion, so a closure or deletion request is handled by us after you email the privacy address below.
- line 119: retention period for any billing records we keep ourselves, for example seven (7) years
- line 120: retention period
- line 121: backup retention period of the hosting provider
- line 153: toll-free number, if required
- line 161: if analytics or marketing cookies are ever added, add a consent banner and describe them here.
- line 185: name and email, if one is appointed
- line 186: name and address, if required
- line 187: name and address, if required

### `terms-of-service.md` (7)

- line 30: which of these Terms and the License Agreement controls if they conflict; see Section 1.4 of the License Agreement.
- line 121: supported releases, for example the previous minor release
- line 155: optional refund window, for example within 14 days of your first payment if you have not deployed the software; for counsel and the owner to decide.
- line 249: optional Enterprise-only intellectual property indemnity, for counsel to decide: we would defend you against third-party claims that the unmodified Proprietary Materials, used as permitted, infringe a patent, copyright or trademark, subject to the cap in Section 6.4 and the usual exclusions.
- line 269: arbitration rules, for example the AAA Commercial Arbitration Rules
- line 269: arbitration seat
- line 278: counsel to confirm the draft position that no cure period applies to breaches of the Acceptable Use Policy, or to name the breaches that get the ten-day cure period.

### `legal-config.mjs` (4)

- line 3: ...
- line 23: designated DMCA agent name, registered with the U.S. Copyright Office
- line 24: registered mailing address
- line 25: effective date

Total: 95 placeholder fields (`pnpm check:legal` prints the distinct list).

## Notes from the build (accuracy review against the code)

Collected while each page was checked against the code. Items marked as owner decisions need an answer before publication.

Terms of Service (code-reviewer's notes, not legal advice)
- The Terms describe the new offer (Pro monthly/yearly, extra deployments, Enterprise annual, Pro instance limit 2); that code is in PR #89, which has merged.
- 7.3 arbitration (per #88): rules and seat are placeholders; no opt-out window, fee allocation or mass-arbitration protocol; class-waiver severability should not leave arbitration standing alone; courts fallback in New Jersey.
- 6.4 liability cap (greater of 12 months' fees or $100) also covers JoobQ OSS/free use at $100; 6.5 exceptions list willful misconduct and negligence causing death/injury but not gross negligence or indemnities; 6.3/6.4 are not mirrored for the customer's liability.
- 6.6 broad customer indemnity ((a) customer content, (d) disputes with your own users) vs 3.5 (JoobQ is not a processor); "Our indemnification" is a placeholder; DPA page now in the suite.
- 4.4/4.7: no refunds (optional 14-day window left as a placeholder), collection costs, dispute = licence ends; auto-renewal notices may be required by state law (California, New York): reminder email and click-to-cancel matching Stripe's portal.
- 4.5/9: 30 days' notice with cancel as the only remedy; section 9 promises a prorated refund option for a material feature reduction, which conflicts with the no-refund rule in 4.4.
- 2.4/5.7: use of usage metadata "to improve the Paid Services", IP addresses and network anomaly flags are personal-data processing; align with the Privacy Policy purposes.
- 2.5: Enterprise offline arrangements are undefined.
- 5.4/3.7: anti-competition and anti-reverse-engineering limits may be restricted in some jurisdictions (EU Software Directive); check against the MIT licence of JoobQ OSS (2.2).
- 8: immediate termination for non-payment and refund of prepaid fees on discontinuation vs 4.6 lapse behaviour.
- 1.2 names the Render mirror domain joobq-website.onrender.com (third-party host).
- Enterprise IP indemnity (6.7) is optional.

### Privacy Policy (S3): owner to confirm
- "Deletion and data export are carried out on request" is a manual process today (no tooling in the control plane); confirm it is a real commitment or build the tooling.
- Purpose 5 (usage metadata to decide what to build and plan capacity): the code uses usage reports only for anomaly detection; keep it only if the business does this.
- `control_tokens` (hashed credentials) and connection requests are not purged on expiry by a scheduled sweep; retention wording is deliberately loose, tighten after counsel review or add them to `Maintenance#sweep`.
- Stripe "fraud screening" row is unverified in code.
- S5 Cookie Policy must list sessionStorage `joobqui.organization` too, and the privacy policy must re-link /cookies there.

### License Agreement (S4): owner to confirm
- Resolved by the merge of PR #89: `src/services/licensing/contracts.cr` now has Pro and Enterprise like the Terms and the Agreement (the earlier Starter/Team mismatch is gone).
- RESOLVED by the owner: JoobQUI and joobq-pro are proprietary. The `joobq-pro` `LICENSE` (an older "JoobQ Pro Commercial License" naming "Azu Toolkit" as licensor, Oregon law, audit right, "Source URL" delivery, perpetual/fixed-term options, 2-week refund) and the MIT metadata of joobqui and joobq-pro were replaced with a short proprietary notice pointing to /license and /terms. Counsel still has to decide how customers who received joobq-pro under the old agreement move to the new License Agreement (placeholder in License Agreement 1.4).
- All 8 SDKs (`sdks/*`) are MIT (LICENSE file and registry metadata, Copyright eliasjpr 2024), so the Agreement treats them as open source (Terms 5.2 allows it); confirm that is intended, and who holds the copyright.
- Delivery of JoobQ Pro (private GitHub repo `azutoolkit/joobq-pro` read access vs "Source URL") and of the JoobQUI image (`ghcr.io/azutoolkit/joobqui-selfhosted`) is not described in the Terms; placeholder in 2.1.
- Placeholders needing decisions: precedence between Agreement and Terms on license scope (1.4), documentation license (2.1), third-party notices URL (2.2), affiliates/contractors/transfer (3.3), trials (3.4), benchmark publication (4.3), supported releases (6.1), audit rights (9.2), charges for past over-use (9.3), export classification/ECCN (12), U.S. government clause (13).
- 3.2: a `--worker` that joins by token runs under the server's license and is not a separate deployment or instance (code: `Bootstrap::Join`, bundle licence); the Terms do not say so.
- 5.5: the payment grace is `JOOBQUI_BILLING_GRACE_DAYS` (default 7, range 0 to 30, a portal setting); Terms 4.7 hard-codes seven days. The Agreement says "default of seven days".
- 5.7: instance counting (distinct instance ids within the last hour) and Pro-key withholding depend on `JOOBQUI_INSTANCE_LIMIT_ENFORCE` (off by default); an installation key does not stop a full copy of a data volume (stated in code), so 4.2 forbids cloning.
- 5.6: on a lapse the SDK gateway stays open (SDK token only), `/api/v1/*` and `/metrics` give 402 except the exempt routes in `licensed_gate.cr`; Pro-only gateway calls give 402 `pro_required`. Matches Terms 4.6.
- Do the "never sends job data" statements hold for support bundles/logs? Only the check-in is claimed; confirm no other telemetry exists (e.g. error reporting, update checks).
- Competing joobq-pro EULA: `lib/joobq_pro/LICENSE` (licensor "AZU TOOLKIT", Source URL delivery, Organization/Limited Enterprise/Site/Appliance license types, audit right 11.2, price cap on liability; shard metadata `license: MIT`) conflicts with the Agreement. Placeholder in Agreement 1.4 (and 2.1 delivery): decide whether it is superseded, replaced or updated, which licensor entity applies, and precedence.
- Repo root `LICENSE` and `shard.yml` of joobqui say MIT, while Agreement 2.1 and Terms 5.2 call JoobQUI source and binaries proprietary. Placeholders in both: align the repository license and package metadata, or limit the proprietary claim to binaries and Docker images, before publication.
- DECIDED by the owner (S4 follow-up): JoobQUI and joobq-pro are proprietary; only the `joobq` repo (JoobQ OSS) and the SDK packages are MIT. The root `LICENSE`/`shard.yml`/README of joobqui and the `LICENSE`/`shard.yml` of joobq-pro were replaced with a proprietary notice pointing to /license and /terms (the joobq-pro one replaces the earlier "Azu Toolkit" EULA). Counsel must still decide how customers who received joobq-pro under the old EULA move to the new Agreement (see the placeholder in Agreement 1.4).
- PR OPEN (found in S4 review): the `joobq` OSS repo's `LICENSE` file was the GNU LGPL v2.1 text while its `shard.yml`/README say MIT, and the Terms and Agreement say "JoobQ OSS is MIT". azutoolkit/joobq#40 replaces it with the MIT text (copyright line `Elias J. Perez`, 2025: the owner confirms holder and year, and that no other contributor's code needs their agreement to relicense). Do not publish these pages before it merges.
- The notices in joobqui and joobq-pro read "Copyright (c) JoobQ, LLC" with no years: confirm the IP assignment from the individual author (SDK LICENSE files say "Copyright (c) 2024 eliasjpr") to the LLC. Trials: the notices allow "a valid subscription or license issued by JoobQ" so 14-day trial keys are covered; Agreement 3.4 (trials) is still open.
- Terms 10 (entire agreement) lists fewer documents than Terms 1.5 and Agreement 14; align the three lists with counsel. Agreement Section 11 says the Terms' liability is unchanged, while the draft in 4.5 extends it to Section 4 breaches: reconcile when counsel decides.

### Cookie Policy and AUP (S5)
- Decided by the owner (2026-11-18): security reports go to support@joobq.io (`securityEmail`, `SECURITY.md`, `security.txt`); there is no security@ mailbox. The lines below that name security@ predate that.
- dmcaEmail, securityEmail and abuseEmail are still legal@/security@/abuse@; contact, privacy, support and billing are support@ (owner-supplied); confirm which mailboxes exist.
- `joobqui.saas` and `joobqui.saas_state` are NOT set by the Portal: `LicensedGate` in the self-hosted server sets them on the customer's own domain ("Sign in with JoobQ"); the Cookie Policy lists them in their own table (Section 5). The server sends the access-token value to the Portal's `/oauth/introspect` and `/oauth/revoke`: the Privacy Policy does not mention that exchange; confirm and add it to 1.2(c) if wanted.
- Portal console storage found in code: `joobqui.theme`, `nuxt-color-mode` (written on load by the colour-mode module; not in the original list), `joobqui.sidebar`, `joobqui.plan`, `joobqui.scope.team/service/worker` (localStorage), `joobqui.organization` (sessionStorage; the console sends it as `X-Organization-ID`). `joobqui.plan` holds `starter`/`team` (code still uses the old tier names; Terms say Pro/Enterprise): align when the console is.
- Docs site (`/docs`, VitePress) also stores `joobq-docs-language`, `vitepress-theme-appearance`, `vitepress:local-search-detailed-list` (localStorage) and `vitepress:local-search-filter` (sessionStorage); listed in Section 4. Privacy 1.2(d) was reworded to match.
- Not verifiable in code: whether Render's load balancer sets any cookie; Stripe's cookies on checkout.stripe.com / billing.stripe.com (placeholder); no analytics/tag manager in the deployed site (checked in repo only); consent-banner position per jurisdiction (counsel); whether `joobqui.plan` and `joobqui.scope.*` count as strictly necessary or functional.
- AUP: owner/counsel decisions left as a placeholder in Section 4: response/fix time, safe-harbor for good-faith research, bug bounty, PGP key / security.txt. Abuse mailbox `abuse@joobq.io` and `security@joobq.io` must exist and be monitored. DMCA reports are pointed at `dmcaEmail` until the DMCA page exists. AUP 2.1/2.6 prohibitions on rate-limit evasion and scraping rely on limits that exist in code (e.g. sign-in/SSO throttles) but no published numbers.
- Open item inherited from Terms: Terms 3.7 and 8 do not cite the AUP; the AUP says the Terms control on conflict. Consider adding a one-line pointer to `/acceptable-use` in Terms 3.7.
- Owner supplied: formation state and governing state New Jersey; contact, privacy, support and billing mail are all support@joobq.io (legal-config.mjs). Still the defaults: security@, abuse@, dmca (legal@) mailboxes, DMCA agent, mailing address, effective date.

### DMCA and DPA (S6)
- DMCA agent: `dmcaAgent` and the telephone are placeholders; the agent must be registered with the U.S. Copyright Office (17 U.S.C. 512(c)(2), renewed every 3 years) before publication or the safe harbor is at risk. `dmcaEmail` is still legal@joobq.io: confirm the mailbox exists and is monitored.
- Hosting facts the DMCA page asserts (verified in this repo only): the Portal has no upload/publish feature; customers type only short text (email, username, organization name/slug, member roles, deployment name up to 100 chars, enrollment-token and API-client names, environment names), visible to their own organization and to us; the Sites are static with no comments or uploads. Owner to confirm nothing outside this repo (e.g. the licence portal front end, support desk) lets customers publish content.
- Repeat-infringer policy: no strike count (placeholder). "We keep a record of accepted notices per account" is a process commitment: the Portal has no DMCA tooling. Retention of notices and whether we share them with a transparency database are placeholders.
- Counter-notice: 10 to 14 business days per 512(g)(2)(C); "business day" definition is a placeholder.
- The AUP section 3 still points IP reports at dmcaEmail without linking /dmca; consider linking it. Terms 1.5/10 and License 14 entire-agreement lists do not name the DMCA Policy or the DPA.
- DPA scope is deliberately narrow: JoobQ is controller for account/billing/licence data (Privacy 1.2, intro); processor only for (1) support materials the customer sends and (2) carrying out the customer's administrators' instructions on organization membership/roles and "Sign in with JoobQ" authentication to its deployments (Privacy 1.2(a), 1.2(c-bis)). Counsel/owner must decide whether (2) really is processing on the customer's behalf or whether Privacy's "we are the controller of account data" means only (1); keep Privacy and DPA in step.
- Terms 3.6 lets us use support material "to improve the Paid Services"; Terms 5.5 and the DPA limit it to responding. Reconcile.
- Subprocessor table copies Privacy 3 (Stripe, Render, email provider placeholder, other placeholder) and adds a column saying Stripe is not in the covered processing (billing data is controller data). Email provider and any support desk/error monitoring remain unnamed.
- Placeholders needing decisions: notice period and objection period for new subprocessors, breach notification hours, audit terms, SCC modules/clauses 7, 9, 11, 17, 18 and UK addendum tables, Swiss coverage, DPF certification of Render/Stripe, government-access commitments (SCC clause 15), liability cap applying to the DPA (Terms 6.4), automatic vs signed DPA and the signing mechanism, DPO and EU/UK representatives, hosting region, deletion deadline and export form (no self-service deletion or export tooling exists).
- Not verifiable in code: Render and Stripe transfer mechanisms and certifications; whether Render stores backups outside the US; whether any email provider or support desk processes customer data; encryption at rest at the host.
- Dormant control-plane code stores sealed customer connection credentials (`environments.sealed_credentials` in `src/services/control_plane/postgres.cr`, the OperationsPort path): confirm it is unused and unreachable in production before relying on "connection strings never reach us" (Privacy 1.1, DPA 2.3); the DMCA page no longer lists connection names.
- DMCA page (/dmca) is not in the footer; it is linked from the AUP (Section 3). Designated-agent details must be publicly accessible (17 U.S.C. 512(c)(2)(A)): consider linking /dmca from the Terms (3.7 or 10) or adding it to the footer once the agent is registered.
- Owner supplied: security, abuse and DMCA mailboxes are also support@joobq.io, so every legal contact address is support@joobq.io (legal-config.mjs). Counsel: the DMCA designated agent registered with the Copyright Office needs its own name and address, and a shared support inbox must be monitored for DMCA notices and counter-notices within the statutory windows.
