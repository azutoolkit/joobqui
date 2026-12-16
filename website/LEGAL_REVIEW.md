# Legal pages: review checklist for counsel

## 2026-12-16: the software became free (MIT). The legal texts are NOT yet revised

JoobQ, JoobQ Pro and JoobQUI are free and open source software under the MIT License from 0.9.0. Nothing is sold, the
licence portal (`app.joobq.io`) and the licence server are gone, and a server contacts nothing of ours. The website now
says so. **The legal texts were deliberately left as they were**, so they still describe subscriptions, fees, trials,
the Portal and the licence check-in. The owner (with counsel) has to revise them; until then they contradict the site.

What changed around them, without touching their wording:

- **Refund Policy removed** (`src/legal/refund-policy.md`, its `docs.json` entry). `/refund` redirects to `/terms`. The
  Terms, the DPA and the Subprocessor List still link or name it.
- **Enterprise order form removed** (`legal-drafts/enterprise-order-form.md`).
- **Price tokens frozen.** `{{priceProMonthly}}`, `{{priceProYearly}}`, `{{priceExtraMonthly}}`, `{{priceExtraYearly}}`,
  `{{deploymentsPro}}`, `{{deploymentsEnterprise}}` used to come from `catalog/pricing.json` (deleted). They are now
  literals in `src/legal/legal-config.mjs`, the last commercial values, only so the Terms keep building word for word.
  Delete them with the passages that use them.
- `legalConfig.reviewed` is still `true`. Setting it to `false` puts the draft banner and `noindex` on every legal page
  and takes them out of the sitemap, which may be the right state until the texts are revised: the owner's call.

To revise: Terms of Service (most of Sections 1 to 5 and 8: paid services, plans, fees, trials, the licence and its
enforcement, suspension for non-payment), Privacy Policy (Portal accounts, billing data, the check-in data, Stripe and
the other processors of the portal), Acceptable Use Policy (the Portal and licence-server rules), the DPA and the
Subprocessor List (the portal's providers), and the page descriptions in `src/legal/docs.json`. Sections below this one
are history and describe the commercial offer as it was.

Status: **published 2026-11-20 on the owner's approval, without counsel sign-off** (`legalConfig.reviewed` is `true` in `src/legal/legal-config.mjs`: no draft banner, no `noindex`, pages in the sitemap). The blanks the drafts carried were settled from what the code does (see the 2026-11-20 section below). Counsel review is still recommended; the open questions listed below stay open.

## Before publishing

1. PR #89 (Pro and Enterprise plans, extra deployments) has merged, so the code now matches the offer the Terms and License Agreement describe. Re-read Terms 2.3 and 4 against the plan limits in `src/services/licensing/` once more before publishing.
2. The company facts in `src/legal/legal-config.mjs` are filled (mailing address and effective date, 2026-11-19).
3. Resolve every `[PLACEHOLDER: ...]` listed below (counsel and owner decisions). `pnpm check:legal` lists them.
4. Settle the open owner decisions at the end of this file (licence files of the other repositories, IP assignment, data-subject request procedure, mailboxes).
5. Have counsel review each document, then set `reviewed: true` in `legalConfig`. The build then fails while any placeholder remains or the draft banner is still shown, and the pages enter the sitemap and lose `noindex`.
6. After the first deploy confirm the canonical address has no trailing slash on the host (`curl -I https://www.joobq.io/terms`, expect 200, not a redirect to `/terms/`).
7. Update the date `lastUpdated` in `legal-config.mjs` whenever a text changes.

## The cut from ten pages to six (2026-11-19)

Approved by the owner on 2026-11-19, after an audit of the drafts. Published now: Terms, Privacy, Refund, DPA, Subprocessors, Acceptable Use. Sections further down that speak of the License Agreement, the Cookie Policy or the DMCA Policy describe the drafts as they were and are kept as history.

- **`/dmca` removed** (redirects to `/acceptable-use`). JoobQ hosts no user content, and the safe harbor of 17 U.S.C. 512 needs a designated agent registered with a street address, which the owner does not publish. Acceptable Use Section 3 now takes infringement reports by email. Counsel: confirm that giving up the safe harbor is acceptable for a service with no user uploads.
- **License Agreement merged into the Terms** (`/license` redirects to `/terms`). Terms 5.3 now says who may use the license (employees and contractors acting for the customer); Terms 5.4 carries the restrictions that only the License text had (forged or borrowed licenses and Pro keys, cloned deployments, replaced trusted keys, a licensing-off build in production) and the U.S. government clause. Not carried over, for counsel to decide whether the Terms need them: export classification and the download restriction, an audit right and charges for past overuse, the documentation license, the third-party notices page, supported releases, benchmark publication, how joined workers count, whether a breach of the new 5.4 sentences is uncapped under Terms 6.5.
- **Cookie Policy merged into Privacy 5.4** (`/cookies` redirects to `/privacy#cookies`). The cookie names and lifetimes are those in `src/initializers/cookies.cr`; the storage keys were found in `frontend/` and `website/`. Left out because the code cannot show it: whether Render's load balancer sets a cookie of its own, and `nuxt-color-mode` (the console's colour-mode module writes it; confirm in a browser and add it). Stripe's cookies are left to Stripe's own cookie policy (link to confirm). Counsel: confirm that no consent banner is needed in the EEA, the United Kingdom and California for the strictly necessary cookies and the preference items.
- **Enterprise order form unpublished** (`/order-form` redirects to `/terms`). The template is in `website/legal-drafts/enterprise-order-form.md`, outside the build, to send on request; it has its own blanks. Terms 4.8 now says the DPA applies as published, with or without an order form (it used to say "where you ask for it"), which is what the DPA itself says.
- **Footer**: the six pages, a Security link to the docs' security and reliability brief, and support@joobq.io.
- Outside the website, for the Software Factory session: the root `LICENSE` (line 14) and `README.md` (line 635) link `https://www.joobq.io/license`, which now redirects to the Terms.

### Open items from the audit, for counsel

As the audit reported them; they are not changed here.

- Precedence: Terms 1.5 no longer has a blank, since only a signed order form can now conflict with the Terms; confirm that is enough.
- Arbitration: DECIDED by the owner (2026-11-19): AAA Commercial Arbitration Rules, seat Newark, New Jersey (Terms 7.3). Counsel to confirm, and to check the consumer point: if the AAA treats a customer as a consumer its consumer rules and clause registry apply; Terms 1.4 limits the Paid Services to businesses and professional developers. Still not in the clause: an opt-out window, fee allocation, a mass-arbitration protocol.
- IP indemnity: DROPPED by the owner (2026-11-19). The Terms have no "Our indemnification" section; "Basis of the bargain" is now 6.7. Counsel may still want a sentence saying no indemnity is given.
- Billing blanks in Terms 4.
- The trial has no terms.
- Terms 4.6 contradicts the software: a paid Pro key is honoured for 7 more days after its 8-day life, and then only new Pro work is refused; rate limits, unique jobs and timeouts keep working (`docs/site/licensing/pro-keys.md`).
- The Terms read as if they govern the MIT library (1.2 and the sections that follow from it).
- No record is stored of a customer's assent at sign-up.
- The entity name: "JoobQ LLC" here, "JoobQ, LLC" in `joobq-pro`; match the certificate of formation.
- Dormant control-plane code stores sealed customer connection credentials, against the "we never receive your credentials" statements.
- DPA Annex II measures and the entity facts (IONOS, Postmark) are unconfirmed.
- A postal address in the Portal's emails (CAN-SPAM); the website now prints the mailing address.

## Clause groups A and B of the audit, and the 30-day promise (2026-11-19)

Approved by the owner on 2026-11-19. Group C is not approved and stays open (below).

- **Terms 1.2, 6.1, 6.4**: the Terms do not govern JoobQ OSS or the open-source SDKs; a US$100 cap for the Sites and unpaid use.
- **Terms 2.7 Trial** (new): one 14-day trial, no grace at its end, US$100 cap, we may decline or end a trial. Facts from `docs/site/licensing/pro-keys.md`.
- **Terms 3.4**: fixes in new releases only. **4.1**: the company is the seller, Stripe is not. **4.2**: auto-renewal paragraph; extra deployments mid-period "as shown on the invoice". **4.4**: no refund or proration except as the Refund Policy states. **4.6**: the Pro key bullet now matches the software (8-day key, 7 more days honoured, then only new Pro work is refused) and adds a no-liability sentence. **4.7**: "Stripe retries the payment"; the grace note is gone (7 days is the code default). **8**: immediate termination where an invoice is unpaid after the 4.7 grace; no cure period for Acceptable Use breaches.
- **Privacy 2** (emails we send) and the legal-basis row for the Portal. **Refund 3 to 5**: one list of four exceptions, payout and after-dispute sentences. **DPA 8.3**: the only remedy for an objection is to stop sending Support Data (the refund of unused prepaid support fees is gone).
- **The 30-day deletion promise is removed** (owner, 2026-11-19): DPA Section 5, Annex I and Annex II and Privacy 4.1 now say Support Data is deleted once the request no longer needs it, and on written request. Lines further down that list "deletion within 30 days" as a commitment predate this.

### Facts only the owner can supply

- SUPPLIED by the owner (Stripe screenshot, 2026-11-19): emails about upcoming renewals (7 days before), expiring cards and failed card and bank-debit payments are on, with a link to the Stripe customer portal to manage the subscription. Terms 4.2 and 4.7 now say so. To fix in Stripe: the "payment method updates" links in those emails point to www.joobq.io (the legacy mixed setting), where a customer cannot update a card; choose "Link to a Stripe-hosted page".
- SUPPLIED by the owner (2026-11-19): JoobQ support staff decide refunds; requests are answered within 48 hours (Refund 4). Counsel: 48 hours is a promise that includes weekends as written.
- SUPPLIED by the owner (Stripe screenshots, 2026-11-19): customers can cancel in the customer portal, effective at the end of the billing period, with a cancellation survey (matches Terms 4.4 and Refund 2). Customers can switch between the monthly and yearly Pro price there; changes apply immediately, with prorated charges and credits invoiced immediately (Terms 4.2 and Refund 3 now say so). Customers cannot change quantities or apply promotion codes there, so extra deployments stay a request to us. Receipts and refund emails are sent by Stripe.
- How an extra deployment added mid-period is charged in practice, and when the slots are removed after a subscription ends (Refund 2 still asks).
- SUPPLIED by the owner (2026-11-19): extra deployments are added by hand, on a request by email (Terms 4.2).
- Whether to offer a refund window.

### Group C, open for counsel

Order of precedence; the carve-outs of 6.5; export controls; the grant for the Portal; a Data Protection Officer or EU/UK representative.

## The mailing address (2026-11-19)

Supplied by the owner: 111 Town Square Pl Ste 1238 PMB 739610, Jersey City, New Jersey 07310-1810, United States (a private mailbox). It is typed once, in `legalConfig.postalAddress`; the contact lines of the six pages, the Privacy Policy's opening sentence, Terms 10 (notices by post), DPA Annex I and Section 12, and the Organization metadata read it. Lines below that say no street address is published, or that a contact by email only may not be enough, predate this. Still outside the website: a postal address in the Portal's emails (CAN-SPAM) and the business address shown by Stripe.

## No cap on extra Pro deployments (2026-11-19)

Owner's decision: Pro no longer limits the extra deployments (it was 3, 4 in all, "more is Enterprise"). Terms 2.3 (the Pro row) and 4.2 and the Refund Policy's price table now say "as many as you ask for", at the catalogue's per-deployment price, added by hand on request. The settings `extraDeploymentsMax` and `deploymentsProTotal` are gone. Counsel to confirm the wording; Enterprise is no longer the only way to more deployments. Lines below that mention the cap predate this.

## Facts supplied by the owner

- Legal entity `JoobQ LLC`, a New Jersey limited liability company; governing state New Jersey.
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

### `data-processing-addendum.md` (0 placeholders; rewritten 2026-11-19 as a support-only DPA)

The owner asked for a DPA that covers only personal data in support material ("Support Data"), with no blanks. The text therefore states commitments and facts that the owner and counsel must confirm before `reviewed` is set to true:

- Scope: JoobQ is a processor for Support Data only; Portal accounts, organization members and roles and "Sign in with JoobQ" are Account Data under the Privacy Policy (the earlier draft's item 2 is dropped). Counsel to confirm that position.
- The opening notice describes licensing as the code has it: tokens verified in the server against built-in keys, the Pro key checked offline, and a check-in with app.joobq.io about every 15 minutes (Terms 2.4). It does not say "no telemetry" or "offline licensing": both would be false.
- Section 1.1: the DPA applies without a signature, incorporated into the Terms and the License Agreement (their entire-agreement clauses now list it).
- Section 4.2 and Annex II: a written duty of confidentiality for everyone with access to support mail. Owner to confirm it exists.
- Annex II: full-disk encryption on company-managed workstations, multi-factor authentication on the email, source-control, hosting and administrative accounts, least-privilege access, no use for training. The owner listed these (with FileVault and hardware-backed MFA) but did not confirm each one when asked; the text says "full-disk encryption" and "multi-factor authentication". Owner to confirm every row is true today.
- Section 5: deletion or anonymization of Support Data within 30 days of closing a request. Owner to confirm it can be kept (the mailbox has no automatic purge that we know of).
- Section 6: breach notice within 72 hours of confirming a breach.
- Section 8: 30 days' notice of a new Subprocessor, 15 days to resolve an objection, remedy limited to stopping (and a refund of unused prepaid fees only where support was bought separately).
- Section 9: SCCs Module Two (Module Three where the customer is a processor), Clause 7 applies, Clause 9 Option 2 with 30 days, Clause 11 optional language off, Clauses 17 and 18 Ireland; UK Addendum B1.0, either party may end it (Table 4); Swiss changes. Counsel to confirm. No reliance on the Data Privacy Framework is claimed.
- Section 10: audits by documentation first, once per 12 months; inspection only after a confirmed breach or on a regulator's demand, at the customer's cost. Liability under the cap of Terms 6.3 to 6.5. Counsel to confirm the cap may apply to the SCCs as between the parties.
- Annex III: IONOS hosts the support mailbox (the owner's answer, 2026-11-19). The entity is written as "IONOS Inc. and its affiliate IONOS SE", location "United States and Germany": owner to confirm the contracting entity and the data location, and that a data-processing agreement with IONOS is in place.
- The DPA prints no mailing address (owner's choice while none is on file). The page header still shows the site-wide "Effective" placeholder, and the draft banner stays while `reviewed` is false.
- Owner's answers of 2026-11-19 (relayed by the Software Factory session, to be confirmed by the owner before publishing): no street address is published, `mailingAddress` is "New Jersey, United States" and the "with its mailing address at" clauses are gone; effective date 2026-11-19; Postmark delivers the Portal's email (legal entity and location to confirm from Postmark's own DPA page); retention is stated as today's behaviour with no invented periods (joobqui#122 tracks the automation).
- A contact by email only may not be enough everywhere. Counsel to check: GDPR Article 13(1)(a) asks for the controller's contact details; CAN-SPAM requires a postal address in commercial email; some customers' procurement and the order form expect a notice address; Stripe shows a business address on receipts if one is set.
- No Data Protection Officer or EU/UK representative is named; counsel to decide whether Article 27 requires one.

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
- 7.3 arbitration (per #88): rules and seat were placeholders until 2026-11-19 (now AAA Commercial Rules, Newark); no opt-out window, fee allocation or mass-arbitration protocol; class-waiver severability should not leave arbitration standing alone; courts fallback in New Jersey.
- 6.4 liability cap (greater of 12 months' fees or $100) also covers JoobQ OSS/free use at $100; 6.5 exceptions list willful misconduct and negligence causing death/injury but not gross negligence or indemnities; 6.3/6.4 are not mirrored for the customer's liability.
- 6.6 broad customer indemnity ((a) customer content, (d) disputes with your own users) vs 3.5 (JoobQ is not a processor); "Our indemnification" was a placeholder and is removed (2026-11-19); DPA page now in the suite.
- 4.4/4.7: no refunds (optional 14-day window left as a placeholder), collection costs, dispute = licence ends; auto-renewal notices may be required by state law (California, New York): reminder email and click-to-cancel matching Stripe's portal.
- 4.5/9: 30 days' notice with cancel as the only remedy; section 9 promises a prorated refund option for a material feature reduction, which conflicts with the no-refund rule in 4.4.
- 2.4/5.7: use of usage metadata "to improve the Paid Services", IP addresses and network anomaly flags are personal-data processing; align with the Privacy Policy purposes.
- 2.5: Enterprise offline arrangements are undefined.
- 5.4/3.7: anti-competition and anti-reverse-engineering limits may be restricted in some jurisdictions (EU Software Directive); check against the MIT licence of JoobQ OSS (2.2).
- 8: immediate termination for non-payment and refund of prepaid fees on discontinuation vs 4.6 lapse behaviour.
- 1.2 names the Render mirror domain joobq-website.onrender.com (third-party host).
- Enterprise IP indemnity: removed (2026-11-19).

### Privacy Policy (S3): owner to confirm
- "Deletion and data export are carried out on request" is a manual process today (no tooling in the control plane); confirm it is a real commitment or build the tooling.
- Purpose 5 (usage metadata to decide what to build and plan capacity): the code uses usage reports only for anomaly detection; keep it only if the business does this.
- `control_tokens` (hashed credentials) and connection requests are not purged on expiry by a scheduled sweep; retention wording is deliberately loose, tighten after counsel review or add them to `Maintenance#sweep`.
- Stripe "fraud screening" row is unverified in code.

### License Agreement (S4): owner to confirm
- Resolved by the merge of PR #89: `src/services/licensing/contracts.cr` now has Pro and Enterprise like the Terms and the Agreement (the earlier Starter/Team mismatch is gone).
- RESOLVED by the owner: JoobQUI and joobq-pro are proprietary. The `joobq-pro` `LICENSE` (an older "JoobQ Pro Commercial License" naming "Azu Toolkit" as licensor, Oregon law, audit right, "Source URL" delivery, perpetual/fixed-term options, 2-week refund) and the MIT metadata of joobqui and joobq-pro were replaced with a short proprietary notice pointing to /license and /terms. Counsel still has to decide how customers who received joobq-pro under the old agreement move to the new License Agreement (placeholder in License Agreement 1.4).
- All 8 SDKs (`sdks/*`) are MIT (LICENSE file and registry metadata, Copyright eliasjpr 2024), so the Agreement treats them as open source (Terms 5.2 allows it); confirm that is intended, and who holds the copyright.
- Delivery of JoobQ Pro (private GitHub repo `azutoolkit/joobq-pro` read access vs "Source URL") and of the JoobQUI image (`ghcr.io/azutoolkit/joobqui-selfhosted`) is not described in the Terms; placeholder in 2.1.
- 3.2: a `--worker` that joins by token runs under the server's license and is not a separate deployment or instance (code: `Bootstrap::Join`, bundle licence); the Terms do not say so.
- 5.5: the payment grace is `JOOBQUI_BILLING_GRACE_DAYS` (default 7, range 0 to 30, a portal setting); Terms 4.7 hard-codes seven days. The Agreement says "default of seven days".
- 5.7: instance counting (distinct instance ids within the last hour) and Pro-key withholding are on unless `JOOBQUI_INSTANCE_LIMIT_ENFORCE=false`; an installation key does not stop a full copy of a data volume (stated in code), so 4.2 forbids cloning.
- 5.6: on a lapse the SDK gateway stays open (SDK token only), `/api/v1/*` and `/metrics` give 402 except the exempt routes in `licensed_gate.cr`; Pro-only gateway calls give 402 `pro_required`. Matches Terms 4.6.
- Do the "never sends job data" statements hold for support bundles/logs? Only the check-in is claimed; confirm no other telemetry exists (e.g. error reporting, update checks).
- Competing joobq-pro EULA: `lib/joobq_pro/LICENSE` (licensor "AZU TOOLKIT", Source URL delivery, Organization/Limited Enterprise/Site/Appliance license types, audit right 11.2, price cap on liability; shard metadata `license: MIT`) conflicts with the Agreement. Placeholder in Agreement 1.4 (and 2.1 delivery): decide whether it is superseded, replaced or updated, which licensor entity applies, and precedence.
- Repo root `LICENSE` and `shard.yml` of joobqui say MIT, while Agreement 2.1 and Terms 5.2 call JoobQUI source and binaries proprietary. Placeholders in both: align the repository license and package metadata, or limit the proprietary claim to binaries and Docker images, before publication.
- DECIDED by the owner (S4 follow-up): JoobQUI and joobq-pro are proprietary; only the `joobq` repo (JoobQ OSS) and the SDK packages are MIT. The root `LICENSE`/`shard.yml`/README of joobqui and the `LICENSE`/`shard.yml` of joobq-pro were replaced with a proprietary notice pointing to /license and /terms (the joobq-pro one replaces the earlier "Azu Toolkit" EULA). Counsel must still decide how customers who received joobq-pro under the old EULA move to the new Agreement (see the placeholder in Agreement 1.4).
- PR OPEN (found in S4 review): the `joobq` OSS repo's `LICENSE` file was the GNU LGPL v2.1 text while its `shard.yml`/README say MIT, and the Terms and Agreement say "JoobQ OSS is MIT". azutoolkit/joobq#40 replaces it with the MIT text (copyright line `Elias J. Perez`, 2025: the owner confirms holder and year, and that no other contributor's code needs their agreement to relicense). Do not publish these pages before it merges.
- The notices in joobqui and joobq-pro read "Copyright (c) JoobQ LLC" with no years: confirm the IP assignment from the individual author (SDK LICENSE files say "Copyright (c) 2024 eliasjpr") to the LLC. Trials: the notices allow "a valid subscription or license issued by JoobQ" so 14-day trial keys are covered; Agreement 3.4 (trials) is still open.
- Terms 10 (entire agreement) lists fewer documents than Terms 1.5 and Agreement 14; align the three lists with counsel. Agreement Section 11 says the Terms' liability is unchanged, while the draft in 4.5 extends it to Section 4 breaches: reconcile when counsel decides.

### Cookie Policy and AUP (S5)
- Decided by the owner (2026-11-18): security reports go to support@joobq.io (`securityEmail`, `SECURITY.md`, `security.txt`); there is no security@ mailbox. The lines below that name security@ predate that.
- `joobqui.saas` and `joobqui.saas_state` are NOT set by the Portal: `LicensedGate` in the self-hosted server sets them on the customer's own domain ("Sign in with JoobQ"); the Cookie Policy lists them in their own table (Section 5). The server sends the access-token value to the Portal's `/oauth/introspect` and `/oauth/revoke`: the Privacy Policy does not mention that exchange; confirm and add it to 1.2(c) if wanted.
- Portal console storage found in code: `joobqui.theme`, `nuxt-color-mode` (written on load by the colour-mode module; not in the original list), `joobqui.sidebar`, `joobqui.plan`, `joobqui.scope.team/service/worker` (localStorage), `joobqui.organization` (sessionStorage; the console sends it as `X-Organization-ID`). `joobqui.plan` holds `starter`/`team` (code still uses the old tier names; Terms say Pro/Enterprise): align when the console is.
- 2026-11-22: the storage table of Privacy 5.4 gained `nuxt-color-mode` (seen in a browser: the Portal console writes it on first load) and `joobqui.billing` (set and cleared with `joobqui.plan`, `frontend/console/utils/plan.ts`); `lastUpdated` moved to that date. A factual correction of the table, no change to what is collected; owner to confirm.
- Docs site (`/docs`, VitePress) also stores `joobq-docs-language`, `vitepress-theme-appearance`, `vitepress:local-search-detailed-list` (localStorage) and `vitepress:local-search-filter` (sessionStorage); listed in Section 4. Privacy 1.2(d) was reworded to match.
- Not verifiable in code: whether Render's load balancer sets any cookie; Stripe's cookies on checkout.stripe.com / billing.stripe.com (placeholder); no analytics/tag manager in the deployed site (checked in repo only); consent-banner position per jurisdiction (counsel); whether `joobqui.plan` and `joobqui.scope.*` count as strictly necessary or functional.
- AUP: owner/counsel decisions left as a placeholder in Section 4: response/fix time, safe-harbor for good-faith research, bug bounty, PGP key / security.txt. Abuse mailbox `abuse@joobq.io` and `security@joobq.io` must exist and be monitored. DMCA reports are pointed at `dmcaEmail` until the DMCA page exists. AUP 2.1/2.6 prohibitions on rate-limit evasion and scraping rely on limits that exist in code (e.g. sign-in/SSO throttles) but no published numbers.
- Open item inherited from Terms: Terms 3.7 and 8 do not cite the AUP; the AUP says the Terms control on conflict. Consider adding a one-line pointer to `/acceptable-use` in Terms 3.7.
- Owner supplied: formation state and governing state New Jersey; contact, privacy, support and billing mail are all support@joobq.io (legal-config.mjs). Still the defaults: security@, abuse@, dmca (legal@) mailboxes, DMCA agent, mailing address, effective date.

### DMCA and DPA (S6)
- Hosting facts the DMCA page asserts (verified in this repo only): the Portal has no upload/publish feature; customers type only short text (email, username, organization name/slug, member roles, deployment name up to 100 chars, enrollment-token and API-client names, environment names), visible to their own organization and to us; the Sites are static with no comments or uploads. Owner to confirm nothing outside this repo (e.g. the licence portal front end, support desk) lets customers publish content.
- DPA scope is deliberately narrow: JoobQ is controller for account/billing/licence data (Privacy 1.2, intro); processor only for (1) support materials the customer sends and (2) carrying out the customer's administrators' instructions on organization membership/roles and "Sign in with JoobQ" authentication to its deployments (Privacy 1.2(a), 1.2(c-bis)). Counsel/owner must decide whether (2) really is processing on the customer's behalf or whether Privacy's "we are the controller of account data" means only (1); keep Privacy and DPA in step.
- Terms 3.6 now limits support material to providing support and points at the DPA (reconciled 2026-11-19).
- Subprocessor table copies Privacy 3 (Stripe, Render, email provider placeholder, other placeholder) and adds a column saying Stripe is not in the covered processing (billing data is controller data). Email provider and any support desk/error monitoring remain unnamed.
- Placeholders needing decisions: notice period and objection period for new subprocessors, breach notification hours, audit terms, SCC modules/clauses 7, 9, 11, 17, 18 and UK addendum tables, Swiss coverage, DPF certification of Render/Stripe, government-access commitments (SCC clause 15), liability cap applying to the DPA (Terms 6.4), automatic vs signed DPA and the signing mechanism, DPO and EU/UK representatives, hosting region, deletion deadline and export form (no self-service deletion or export tooling exists).
- Not verifiable in code: Render and Stripe transfer mechanisms and certifications; whether Render stores backups outside the US; whether any email provider or support desk processes customer data; encryption at rest at the host.
- Dormant control-plane code stores sealed customer connection credentials (`environments.sealed_credentials` in `src/services/control_plane/postgres.cr`, the OperationsPort path): confirm it is unused and unreachable in production before relying on "connection strings never reach us" (Privacy 1.1, DPA 2.3); the DMCA page no longer lists connection names.

## Published without counsel sign-off (2026-11-20)

The owner approved publication on 2026-11-20 and asked for the draft status to be removed. The 19 blanks were filled from the code and the repository, not from legal advice:

- **Security reporting** (Acceptable Use, Section 4): the 3 business day acknowledgement, 10 business day assessment and 90 day fix target of `SECURITY.md`, a good-faith safe harbor, no bug bounty, and the published `security.txt`. These are commitments: confirm them.
- **Sites**: stated to use no advertising cookies, cross-site tracking or third-party analytics (checked: no analytics scripts in `website/src`). Update the Privacy Policy before adding any.
- **Marketing email**: stated as not sent; opt-in and unsubscribe if it ever is.
- **Providers**: Stripe and Render locations and transfer mechanisms point at their own documentation; the list is stated to be complete for the Portal and license server (the code calls only Stripe's API and the configured mail server). GitHub is stated to receive image and shard downloads as its own controller.
- **Contacts**: no Data Protection Officer and no EU or UK representative are stated as appointed. Online-only, so email is the CCPA request channel. All addresses are still `support@joobq.io`.
- **Extra deployments** (Refund Policy): they stop with the subscription because the license ends with it.
- **Audit streaming**: described as available (the sender, `Siem::Runner`, ships).

Still for counsel: liability cap, the 4.4 refund window, the arbitration clause (AAA, Newark), the international transfer wording, and whether the controller-to-controller position on GitHub and on SIEM destinations is right.
