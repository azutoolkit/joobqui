## 1. Introduction and Acceptance of Terms

### 1.1 Who we are

These Terms of Service (the "**Terms**") are a binding agreement between **{{companyName}}**, a {{formationState}} {{entityType}} ("**JoobQ**", "**we**", "**us**", "**our**"), and the person or organization that accesses or uses JoobQ ("**you**", "**your**", "**Customer**").

### 1.2 What these Terms cover

These Terms govern your use of:

- the websites at **joobq.io** and **joobq-website.onrender.com** (the latter is a mirror of the same site; these Terms apply identically to both), and the documentation published there (together, the "**Sites**");
- the licensing and account portal at **app.joobq.io** (the "**Portal**");
- **JoobQ Pro**, our commercial Crystal shard that adds event-sourced durable workflows and sagas;
- **JoobQUI**, our licensed operator console and multi-language SDK gateway, which you run yourself (the "**Self-Hosted Software**"), including its Docker images and Docker Compose files; and
- the SDKs we publish for Python, TypeScript, Go, Rust, Ruby, Java, PHP and .NET, to the extent they are not separately licensed under an open-source license.

JoobQ Pro, JoobQUI, the Portal and the licensing service are together the "**Paid Services**".

These Terms do not govern JoobQ OSS (the open-source job queue library for Crystal) or any SDK or other component we publish under an open-source license. Each is licensed to you solely under its own open-source license (for JoobQ OSS, the MIT License), and nothing in these Terms limits, conditions or adds to the rights that license gives you.

### 1.3 Acceptance

You accept these Terms by creating an account, purchasing a subscription, downloading, installing or running the Paid Services, or otherwise using the Sites or Paid Services. If you accept on behalf of a company or other entity, you represent that you have authority to bind it, and "you" means that entity. If you do not agree, do not use the Paid Services.

### 1.4 Business use only

The Paid Services are for businesses and professional developers. You must be at least 18 years old and legally able to enter a contract. The Paid Services are not offered to consumers for personal, family or household use.

### 1.5 Order of precedence

If you and we sign a separate written agreement or order form (typically for Enterprise), that document controls over these Terms where they conflict. Otherwise, these Terms, the [Acceptable Use Policy](/acceptable-use), the pricing page in effect when you purchase, our [Refund Policy](/refund), our [Privacy Policy](/privacy) and, for personal data in support material, our [Data Processing Addendum](/dpa) together make up the entire agreement about the Paid Services. The Acceptable Use Policy is incorporated into these Terms and applies to the Sites, the Portal and the Paid Services; the Privacy Policy describes how we handle personal data and, in its Section 5.4, which cookies and browser-storage items we set.

---

## 2. Account Registration and Licensing Tiers

### 2.1 Accounts

To buy or manage a Paid Service you must create a Portal account and, for organizations, an organization record. You agree to give accurate information, keep your credentials confidential, enable multi-factor authentication where we offer it, and notify us promptly at [{{securityEmail}}](mailto:{{securityEmail}}) if you suspect unauthorized access. You are responsible for all activity under your account and for everyone you add to your organization.

### 2.2 The open-source boundary

| | JoobQ OSS | Paid Services |
|---|---|---|
| **What it is** | Redis-backed job queues for Crystal | JoobQ Pro (durable workflows and sagas) and JoobQUI (operator console and SDK gateway) |
| **License** | MIT License, set out in the repository's `LICENSE` file | These Terms and the license in Section 5 |
| **Key or subscription** | None | Paid subscription and license check-in required |
| **Price** | $0 | Pro or Enterprise |

Nothing in these Terms restricts rights the MIT License grants you in JoobQ OSS. If these Terms and the MIT License conflict about JoobQ OSS source code, the MIT License controls.

### 2.3 Tiers

| Tier | Price | Summary |
|---|---|---|
| **Free Forever** | $0 | JoobQ OSS under the MIT License. No account or key. |
| **Pro** | {{priceProMonthly}} per month, or {{priceProYearly}} per year, bought self-serve in the Portal | A licensed self-hosted JoobQUI console with unlimited console accounts, {{deploymentsPro}} deployment and JoobQ Pro included. No single sign-on. Up to {{extraDeploymentsMax}} extra deployments ({{deploymentsProTotal}} in all) at {{priceExtraMonthly}} per month or {{priceExtraYearly}} per year each, added by us on request (every registered deployment address counts, production or not); more than that is Enterprise. |
| **Enterprise** | From {{priceEnterpriseYearly}} per year, by order form and invoice | Unlimited console accounts, {{deploymentsEnterprise}} deployments, single sign-on and JoobQ Pro included. More deployments by custom quote, under an order form signed by both parties. |

The features, console-account limits and deployment limits of each tier are those shown on our pricing page when you subscribe, or in your Enterprise order form. A "**deployment**" is one logical installation of JoobQUI identified by a single public origin and instance credential; application replicas that share an origin and instance credential count as one deployment. Every paid tier includes the JoobQ Pro entitlement; there is no separate Pro charge. We may change tier contents for new subscriptions at any time, and for existing subscriptions as described in Section 4.5.

The number of **instances** of one deployment running at the same time (replicas, or the old and the new copy during an update) has a soft limit: Pro 2, Enterprise unlimited. Above it we flag the licence, may notify your account administrators, and, where enforcement is switched on, may withhold the JoobQ Pro key from the extra instances; we do not otherwise stop them.

### 2.4 Automatic license check-in

Paid Services verify their license by connecting to our license server at `app.joobq.io` over HTTPS. You acknowledge and agree that:

1. **Frequency.** JoobQUI checks in with the license server automatically at start-up and then about every 15 minutes while it runs.
2. **What is sent.** Each check-in sends only license and usage metadata: the deployment's public origin (the address you configured for it), the JoobQUI version, an instance identifier, the number of active console users, the number of registered workers, and the JoobQ Pro features in use. Our servers also receive the network (IP) address from which the request arrives, as any server does. Section 1.2(c) of the [Privacy Policy](/privacy) describes this data in full.
3. **What is not sent.** Check-ins do not include your jobs, workflow histories, job arguments or payloads, database or Redis connection strings, API tokens, or encryption keys. See the Privacy Policy.
4. **What comes back.** The license server returns a signed entitlement describing your tier, console-account limit, deployment limit and paid-through date, and may renew the JoobQ Pro entitlement token for your deployment.
5. **Why.** We use the check-in to verify that your subscription is paid, that you are within your tier's limits (the number of deployments, and the number of instances of one deployment running at the same time, see Section 2.3), to flag use that looks like a copy of your licence, and to deliver license-related notices.

You may not block, spoof, replay or alter check-ins, forge entitlements, or use a license on more deployments than your tier allows.

### 2.5 Seven-day grace period for unreachable servers

If your JoobQUI server cannot reach the license server (for example, because of an outage or because your network is offline), it keeps its most recent verified entitlement for a grace period of about **seven (7) days**, subject to these conditions:

- the grace period runs from the **last successful check-in**, not from the time of the first failed attempt;
- it applies only if the deployment has completed at least one successful check-in since it started, so a server that has never reached the license server has no grace period;
- it applies only while your subscription's paid-through date has not passed;
- it applies only to a license server that cannot be reached or does not give a valid answer: if the license server answers and refuses (for example because the subscription is unpaid or the deployment is disabled), there is no grace period;
- the period is measured by the running process, so a restart during an outage starts without grace until the next successful check-in; and
- it is a continuity measure, not an extension of your subscription, and does not entitle you to a refund or credit.

When the grace period ends without a successful check-in, the deployment is treated as unlicensed and Section 4.6 applies. Restoring connectivity restores your entitlement at the next successful check-in, if your subscription is then in good standing. If your security policy forbids outbound connections to `app.joobq.io`, contact us about an Enterprise arrangement before you deploy.

### 2.6 Registration of deployments

You must register each deployment through the Portal, by device code or enrollment token, as the documentation describes, and may register no more deployments than your tier allows. Do not share deployment credentials between unrelated organizations. The label "Sign in with JoobQ" is used for two separate steps: on the server's setup page it starts this registration, and on a registered server's sign-in page it lets people sign in with their Portal account, which is a separate OAuth sign-in; what each sends us is described in Sections 1.2(c) and 1.2(c-bis) of the [Privacy Policy](/privacy).

### 2.7 Trial

An organization may start one 14-day trial of JoobQUI and JoobQ Pro from the Portal, without a payment method. For the life of the trial key we grant you the license in Section 5.3 for evaluation and internal use on a server you control. A trial server uses local accounts only and does not contact the license server. When the trial key expires there is no grace period: the console stops serving requests and answers that a paid license is required (its Settings page stays reachable), new JoobQ Pro work is refused as Section 4.6 describes, your workers keep running ordinary jobs through the SDK gateway, and nothing in your infrastructure is deleted. A trial does not become a paid subscription unless you buy one. **THE TRIAL IS PROVIDED "AS IS"; SECTION 6 APPLIES TO IT, AND OUR TOTAL LIABILITY FOR A TRIAL WILL NOT EXCEED US$100.** We may decline or end a trial at any time.

---

## 3. Use of Self-Hosted Software (JoobQUI)

JoobQUI runs on infrastructure you own or control. We do not host it, operate it, or have access to it. This allocation of responsibility is fundamental to the Paid Services and to our pricing.

### 3.1 Your infrastructure

You are solely responsible for providing, configuring, securing, monitoring, scaling, patching and backing up everything JoobQUI runs on and connects to, including:

- **Redis 6.2 or later**, which holds your JoobQ jobs, queues, workflow data and operational state. You choose and are responsible for its persistence settings (RDB/AOF), memory limits and **eviction policy**, replication, access control, TLS and network exposure. Memory eviction, restarts without persistence, and failover data loss are risks you control.
- **PostgreSQL**, which holds JoobQUI's accounts, API tokens, audit log and notification channels. You are responsible for its availability, backups, restores and upgrades.
- the host, container runtime, Docker Compose configuration, reverse proxy, TLS certificates, DNS, firewall and network boundaries around the deployment.

### 3.2 Securing data and secrets

You are responsible for:

- setting and rotating strong secrets, including the session secret, the secrets key that seals stored credentials, and any payload encryption keys, and for **keeping backups of those keys**. Losing a key makes the data it protects permanently unreadable, and we cannot recover it;
- deciding which job arguments and workflow inputs contain sensitive data, and protecting them, including by using JoobQ's field-level encryption features where appropriate;
- the content of your jobs and the actions your workers take, and the lawfulness of that processing; and
- configuring log levels and retention so that logs do not capture sensitive data you do not want kept.

### 3.3 Access, roles and tokens

You are responsible for deciding who may access the console and with what role (viewer, operator or admin); for onboarding and offboarding users; for the creation, scoping, storage and revocation of API tokens and the SDK gateway token; for enforcing multi-factor authentication and single sign-on policies; and for reviewing the audit log. Anyone who holds a valid credential can act with its permissions, and we are not responsible for actions taken with credentials that were leaked, shared or not revoked.

### 3.4 Keeping the software current

You are responsible for applying updates, including security fixes we publish, in a reasonable time. We publish fixes, including security fixes, in new releases only. We are not responsible for problems in a release other than the most recent one, or in modified images.

### 3.5 Your compliance obligations

You are responsible for complying with the laws that apply to your use of the Paid Services and to the data your applications process, including privacy, security-breach notification, export and sector rules. As between you and us, you are the controller of any personal data in your jobs and workflows, and we are not a processor of it, because we do not receive or access it.

### 3.6 No remote access

We do not access your deployment. If you ask for support, you decide what logs or information to share, and you should remove secrets and personal data first. You grant us permission to use what you send only to provide support. Where it contains personal data, the [Data Processing Addendum](/dpa) applies to it.

### 3.7 Acceptable use

You may not use the Paid Services to violate law or others' rights; to attack, probe or overload systems you do not own or have permission to test; to introduce malware; to bypass licensing or usage limits; or to build a competing licensing or workflow product by copying our proprietary code or images. You must also follow our [Acceptable Use Policy](/acceptable-use), which is incorporated into these Terms and explains what this Section means for our Sites, the Portal and the license server; a breach of it is a breach of these Terms.

---

## 4. Fees, Payment and Cancellation

### 4.1 Billing through Stripe

Paid subscriptions are billed through **Stripe**, our payment processor. By subscribing you authorize us and Stripe to charge your payment method for the subscription fee, taxes and any other amounts you owe. Stripe's terms and privacy policy apply to payment processing. We do not store full card numbers. {{companyName}} is the seller of the Paid Services; Stripe processes payments on our behalf and is not the seller.

### 4.2 Subscriptions renew automatically

Pro is billed monthly or yearly in advance, as you choose at checkout in the Portal; while your subscription has no extra-deployment item, you may switch between the monthly and the yearly Pro price in the Stripe customer portal, and with one we change both items for you on request. A switch takes effect at once: Stripe credits the unused part of the period you paid for and charges the new price for the rest, on an invoice issued at the switch. Enterprise is an annual plan, billed yearly in advance; it is ordered and billed by order form and invoice (Section 4.8). Fees are quoted in U.S. dollars unless stated otherwise.

**Auto-renewal.** Your subscription renews automatically at the end of each monthly or yearly period for another period of the same length, and your payment method is charged the then-current price plus applicable taxes at each renewal, until you cancel. Stripe emails you a reminder about seven days before each renewal. To stop a renewal, cancel in the Stripe customer portal linked from your Portal account before the renewal date (Section 4.4).

**Extra deployments.** Pro includes {{deploymentsPro}} deployment. On request by email to [{{billingEmail}}](mailto:{{billingEmail}}), we add by hand up to {{extraDeploymentsMax}} extra deployments ({{deploymentsProTotal}} in all) as an additional item on your Pro subscription, on the same billing period, at the price in Section 2.3; they are not bought in self-serve checkout. More deployments than that need Enterprise. An extra deployment added during a billing period is charged as shown on the invoice issued for the change. We remove an extra deployment on request, effective at the next renewal.

### 4.3 Taxes

Fees exclude sales, use, VAT, GST and similar taxes. We use Stripe Tax to calculate and collect taxes where required; you may be asked for your billing address and tax identification number. You are responsible for any taxes not collected, other than taxes on our net income.

### 4.4 Cancellation

You can cancel at any time (for subscriptions billed through Stripe; invoiced Enterprise terms follow Section 4.8) through the Stripe customer portal linked from your Portal account, **before the next billing date**. Cancellation takes effect at the end of the current paid period, for monthly and yearly plans alike. You keep access to the Paid Services until that date, and you will not be charged again. If you cancel a yearly subscription, it runs to the end of the paid year and does not renew; cancelling does not shorten it or refund the rest of it. The extra-deployment charge ends with the subscription it belongs to. An Enterprise order form may set its own term and notice for non-renewal (Section 4.8). We do not refund or prorate partial periods, unused time or downgrades, except as our [Refund Policy](/refund) states.

### 4.5 Price and plan changes

We may change prices or tier contents. For existing subscribers, changes take effect at the start of a billing period that begins at least 30 days after we notify you by email or in the Portal. If you do not want the change, cancel before it takes effect.

### 4.6 What happens when a license expires or lapses

A license lapses when your subscription ends or is cancelled and the paid period has run out, when payment fails and the grace period in Section 4.7 ends, when a payment is refunded or disputed, when we place a billing hold on your account or disable a deployment, or when the license server refuses a check-in or, if it cannot be reached, the offline grace period in Section 2.5 ends. If your deployments exceed the limit of your tier, the deployments beyond the limit, newest first, are not renewed while the others continue.

- **Console operations lock.** The JoobQUI console's management API and metrics endpoint refuse requests with an **HTTP 402 (Payment Required)** error. Features gated to a higher tier, such as single sign-on, refuse with a 402 error if your tier does not include them.
- **Your applications keep running.** We deliberately do not stop your production workloads because of a billing problem. Your background workers, your queues and the **SDK gateway** continue to run, and your applications continue to enqueue and process jobs, so that your own service availability is preserved. The license, account, settings and worker-join routes remain available so that you can renew. These continuity measures apply to a server that has been connected to a license; a server that has never been connected serves only its setup page.
- **JoobQ Pro entitlement.** JoobQ Pro verifies its own signed Pro key, which we renew at each check-in. A paid Pro key is valid for about eight days and never beyond your paid-through date plus seven days. If it is not renewed, the software honors an expired paid key for about seven more days and then treats it as lapsed; a trial key lapses when it expires. On a lapsed key, Pro work already accepted (such as workflow runs in flight) may finish, and new Pro work (such as starting a workflow run, creating or changing a workflow schedule or a batch, and Pro metrics and alerting) is refused with HTTP 402. If we disable a deployment or the license server refuses its credentials, the deployment drops its Pro key at once. Continued technical operation after a license has ended is a continuity measure only: it is not a license, an extension of your subscription or a waiver, and gives no right to a refund or credit. We are not liable for loss of console access or Pro features that follows a lapsed license or an expired grace period.
- **Your data is untouched.** We do not delete, lock or access your data, because it is in your infrastructure.
- **Reactivation.** The console unlocks at your next successful check-in after your subscription returns to good standing.

### 4.7 Failed payments, refunds and disputes

If a renewal payment fails, Stripe retries the payment and emails you. Your access continues for up to **seven (7) days** from the start of the unpaid period; if the invoice is still unpaid after that, the license lapses under Section 4.6. This failed-payment grace is separate from the offline grace period of Section 2.5: one does not extend the other. If we give a full refund of your latest payment, or you dispute or charge back a payment, the license ends immediately. You agree to contact us before filing a dispute so that we can try to resolve the problem. We may charge reasonable collection costs where permitted by law.

### 4.8 Enterprise

Enterprise is an annual plan, ordered and billed by order form and invoice. Where an order form is used, Enterprise fees, term, renewal, invoicing and payment terms are set out in it, with the annual term, the number of deployments and the support. The [Data Processing Addendum](/dpa) applies as published, with or without an order form. We send our order form template on request. We may grant Enterprise entitlements manually, and invoice outside Stripe.

---

## 5. Intellectual Property

### 5.1 JoobQ OSS

JoobQ OSS source code is licensed to everyone under the **MIT License** in its repository. The MIT License, not these Terms, governs your use, modification and redistribution of that code. Third-party open-source components keep their own licenses.

### 5.2 Proprietary materials

The following are proprietary to JoobQ and its licensors and are **not** open source: the JoobQ Pro shard; the JoobQUI source code, binaries and **Docker images**; the Portal and licensing service; our SDKs and documentation that we do not mark as open source; and our trademarks, logos and the JoobQ name (together, the "**Proprietary Materials**"). All rights not expressly granted are reserved.

### 5.3 License to you

While your subscription is in good standing, we grant you a limited, non-exclusive, non-transferable, non-sublicensable, revocable license to install and run the Proprietary Materials on infrastructure you control, for up to the number of deployments and console accounts of your tier, to operate your own applications and your organization's internal operations, and to make reasonable copies for backup and deployment. The license is for you, and for your employees and contractors acting on your behalf and under your responsibility.

### 5.4 Restrictions

Unless the law or an open-source license that applies to a specific component gives you the right regardless of this restriction, you may not: copy, modify, translate or create derivative works of the Proprietary Materials (except configuration); decompile, reverse engineer or attempt to extract source code or license-verification keys from them; remove or alter notices; circumvent, disable or interfere with license checks, signature verification or usage limits; sell, rent, lease, sublicense or provide the Proprietary Materials as a hosted service or to third parties on a managed or resale basis; use them to build a competing product; or use the JoobQ name or logos without our written consent.

You may not forge, edit or reuse a license, an entitlement or a JoobQ Pro key, or use one issued to another organization or deployment; copy a deployment's data volume, installation key or credentials so that it runs as another deployment; replace the public keys the software trusts; or run a build with licensing switched off in production.

The Proprietary Materials are "commercial computer software" and "commercial computer software documentation" under 48 C.F.R. 12.212 and 227.7202; U.S. government users receive only the rights these Terms give every customer.

### 5.5 Your data and your code

You own your jobs, workflow definitions, payloads, application code and all data in your infrastructure ("**Customer Content**"). We receive no rights in Customer Content because we do not receive it. If you voluntarily send us any (for example in a support ticket), you grant us a limited license to use it to respond to you.

### 5.6 Feedback

If you give us suggestions, ideas or feedback, you grant us a perpetual, irrevocable, worldwide, royalty-free license to use it without obligation to you. Feedback is not Customer Content.

### 5.7 Usage metadata

We own the license and usage metadata described in Section 2.4 and may use it to operate, secure and improve the Paid Services, in each case in line with the Privacy Policy.

---

## 6. Disclaimers, Limitation of Liability and Indemnification

### 6.1 "As is"

**THE SITES AND PAID SERVICES ARE PROVIDED "AS IS" AND "AS AVAILABLE," WITHOUT WARRANTIES OF ANY KIND. TO THE FULLEST EXTENT PERMITTED BY LAW, WE DISCLAIM ALL WARRANTIES, EXPRESS, IMPLIED OR STATUTORY, INCLUDING IMPLIED WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE, TITLE AND NON-INFRINGEMENT, AND ANY WARRANTY THAT THE SOFTWARE WILL BE UNINTERRUPTED, ERROR-FREE, SECURE OR FREE OF HARMFUL COMPONENTS, OR THAT JOBS WILL BE PROCESSED EXACTLY ONCE OR WITHIN ANY TIME.** Job queue and workflow software depends on your infrastructure, network and code; you must design your applications to tolerate retries, duplicates, delays and failures.

### 6.2 Your infrastructure, your data

Because Customer Content and all job, workflow and payload data stay inside your own Redis and PostgreSQL instances and network, **we do not hold, access or control that data and are not responsible for**:

- data breaches or unauthorized access to your infrastructure, credentials, tokens or keys, or to data in them;
- loss, corruption, expiry or unavailability of data in your Redis or PostgreSQL, including from cache eviction, memory exhaustion, missing or failed persistence, failover, restarts or operator error;
- loss of data caused by lost or rotated encryption keys;
- the content or effects of jobs your workers run; or
- failures of third-party infrastructure, cloud providers or networks you use,

in each case except to the extent caused by our breach of these Terms. Nothing in this Section excludes liability that cannot be excluded by law.

### 6.3 Exclusion of certain damages

**TO THE FULLEST EXTENT PERMITTED BY LAW, NEITHER PARTY WILL BE LIABLE FOR ANY INDIRECT, INCIDENTAL, SPECIAL, CONSEQUENTIAL, EXEMPLARY OR PUNITIVE DAMAGES, OR FOR LOST PROFITS, REVENUE, GOODWILL, DATA OR BUSINESS OPPORTUNITIES, OR COSTS OF SUBSTITUTE SERVICES, ARISING OUT OF OR RELATED TO THESE TERMS OR THE SITES OR SERVICES, UNDER ANY THEORY OF LIABILITY, EVEN IF ADVISED OF THEIR POSSIBILITY.**

### 6.4 Cap

**OUR TOTAL AGGREGATE LIABILITY ARISING OUT OF OR RELATED TO THESE TERMS, THE SITES AND THE PAID SERVICES WILL NOT EXCEED THE GREATER OF (A) THE AMOUNTS YOU PAID US FOR THE PAID SERVICES IN THE TWELVE (12) MONTHS BEFORE THE EVENT THAT GAVE RISE TO THE CLAIM AND (B) US$100.** For the Sites and any use for which you paid us nothing, our total liability will not exceed US$100. JoobQ OSS and our open-source SDKs are provided solely under their open-source licenses, including the warranty disclaimers and limitations of liability in those licenses. These limits apply even if a remedy fails of its essential purpose.

### 6.5 Exceptions

The exclusions and cap do not limit liability for fraud or fraudulent misrepresentation, for death or personal injury caused by negligence, for willful misconduct, your payment obligations, your breach of Section 5.4, or anything else that applicable law does not allow to be limited. Some jurisdictions do not allow certain limits, so some of the above may not apply to you.

### 6.6 Indemnification by you

You will defend, indemnify and hold harmless JoobQ and its officers, directors, employees and agents from claims, damages, liabilities, fines, costs and expenses (including reasonable attorneys' fees) arising from: (a) Customer Content or the data your applications process; (b) your use of the Paid Services in violation of these Terms or applicable law; (c) your breach of Section 5.4 or 3.7; or (d) a dispute between you and your own users or customers. We will notify you promptly of a claim, let you control its defense and settlement (but you may not settle in a way that admits fault by us or imposes obligations on us without our consent), and reasonably cooperate at your cost.

### 6.7 Our indemnification

[PLACEHOLDER: optional Enterprise-only intellectual property indemnity, for counsel to decide: we would defend you against third-party claims that the unmodified Proprietary Materials, used as permitted, infringe a patent, copyright or trademark, subject to the cap in Section 6.4 and the usual exclusions.] For other tiers we provide no intellectual property indemnity.

### 6.8 Basis of the bargain

You acknowledge that our prices reflect these allocations of risk and that they are a fundamental part of the agreement.

---

## 7. Governing Law and Jurisdiction

### 7.1 Governing law

These Terms and any dispute arising out of or relating to them or the Paid Services are governed by the laws of **{{governingState}}**, without regard to its conflict-of-laws rules. The UN Convention on Contracts for the International Sale of Goods does not apply.

### 7.2 Informal resolution

Before starting a formal proceeding, each party will first send written notice of the dispute to the other and try in good faith to resolve it for at least thirty (30) days. Send notices to us at [{{contactEmail}}](mailto:{{contactEmail}}).

### 7.3 Binding arbitration and class-action waiver

Subject to Section 7.2, any dispute that is not resolved informally will be settled by **binding individual arbitration** administered under the [PLACEHOLDER: arbitration rules, for example the AAA Commercial Arbitration Rules] with its seat in [PLACEHOLDER: arbitration seat], by one arbitrator, in English. **You and we each waive the right to a jury trial and to bring or take part in any class, collective or representative action.** The arbitrator may not consolidate claims or award relief to anyone but the parties. Either party may bring an individual claim in small-claims court, and may seek injunctive relief in any competent court to protect its intellectual property or confidential information. If this Section 7.3 is held unenforceable as to a claim, that claim will be heard exclusively in the state courts located in, and the federal courts for, {{governingState}}, and each party submits to their personal jurisdiction.

---

## 8. Term, Suspension and Termination

- **Term.** These Terms apply from when you accept them until terminated.
- **By you.** You may stop using the Paid Services and cancel at any time (Section 4.4).
- **By us.** We may suspend or terminate your account or license, with notice where practicable, if you materially breach these Terms and do not cure within ten (10) days of notice (or immediately where an invoice remains unpaid after the grace period in Section 4.7, for breach of Section 5.4 or 3.7, for a security risk, for legal reasons, or if you tamper with licensing), or if we discontinue the Paid Services (in which case we will refund prepaid fees for the unused period).
- **Breach of the Acceptable Use Policy.** A breach of the [Acceptable Use Policy](/acceptable-use) is a breach of Section 3.7, so suspension or termination for it needs no cure period. Short of that, and without a cure period or prior notice, we may also take the narrower steps of Section 5.1 of that Policy, in proportion to the problem: rate-limit or block requests or addresses, refuse a request, or suspend a token or other credential or the license of a deployment.
- **Effect.** Your licenses end on termination. You must stop using and delete the Proprietary Materials, though your own data in your infrastructure remains yours and is unaffected. Sections 2.4 (as to past use), 4 (as to amounts owed), 5, 6, 7, 8 and 10 survive, together with Sections 5.3, 5.4 and 6 of the Acceptable Use Policy.
- **Data export.** Because your data is in your infrastructure, you do not need to export it from us. We will provide your invoices and account records on request.

## 9. Changes to the Terms and Services

We may update these Terms. If a change is material we will post the new version on joobq.io, update the "Last updated" date, and notify account holders by email or in the Portal at least **30 days** before it takes effect, except where we must act sooner for legal or security reasons. Continued use after the effective date is acceptance; if you do not agree, cancel before then. We may also modify, add or remove features of the Paid Services, but will not materially reduce the features of your paid tier during a paid period without notice and a prorated refund option.

## 10. General

- **Support.** Support channels and response targets for each tier are listed on our pricing page or in your order form. Unless an order form says otherwise, we provide no uptime guarantee for the Portal or license server and no service-level credits.
- **Confidentiality.** Non-public information that a party designates as confidential, or that a reasonable person would understand to be, will be protected with reasonable care and used only for the purposes of these Terms. This does not cover information that is public, independently developed, lawfully obtained from others, or required to be disclosed by law.
- **Publicity.** With your consent (which may be by email), we may name you as a customer and use your logo on our Sites.
- **Beta features.** Features we label alpha, beta or preview are provided without any warranty and may change or be withdrawn.
- **Export and sanctions.** You will comply with applicable export-control and sanctions laws and represent that you are not on a restricted-party list or located in an embargoed jurisdiction.
- **Assignment.** You may not assign these Terms without our prior written consent, except to a successor in a merger or sale of substantially all your business that is not our competitor. We may assign these Terms to an affiliate or successor.
- **Force majeure.** Neither party is liable for delay or failure caused by events beyond its reasonable control (other than payment obligations).
- **Notices.** We may give notice by email to your account address, in the Portal, or by posting on the Sites. You must give us notice at [{{contactEmail}}](mailto:{{contactEmail}}).
- **Entire agreement; severability; waiver.** These Terms, with the [Acceptable Use Policy](/acceptable-use), the [Privacy Policy](/privacy), the [Refund Policy](/refund), the [Data Processing Addendum](/dpa) and any order form, are the entire agreement on their subject and supersede earlier discussions. If a provision is unenforceable, the rest remains in effect, and the provision is limited to the minimum extent necessary. A failure to enforce a right is not a waiver. No third-party beneficiaries, except indemnified parties.
- **Relationship.** The parties are independent contractors.
- **Reporting security issues.** Please report vulnerabilities in JoobQ to [{{securityEmail}}](mailto:{{securityEmail}}). We ask you to give us reasonable time to fix them before disclosure.

## 11. Contact

- {{companyName}}, {{mailingAddress}}
- Legal: [{{contactEmail}}](mailto:{{contactEmail}})
- Billing and licensing: [{{billingEmail}}](mailto:{{billingEmail}})
- Security: [{{securityEmail}}](mailto:{{securityEmail}})
