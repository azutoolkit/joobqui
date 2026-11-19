## 1. Introduction and Acceptance

### 1.1 Who we are

This License Agreement (the "**Agreement**") is a binding agreement between **{{companyName}}**, a {{formationState}} {{entityType}} with its mailing address at {{mailingAddress}} ("**JoobQ**", "**we**", "**us**", "**our**"), and the person or organization that installs or runs the Licensed Software ("**you**", "**your**", "**Customer**").

### 1.2 Relationship to the Terms of Service

This Agreement is part of, and is incorporated into, our [Terms of Service](/terms) (the "**Terms**"). Sections 1.5, 5.3 and 10 of the Terms incorporate it for JoobQ Pro and JoobQUI. It sets out in more detail the license in Sections 5.3 and 5.4 of the Terms, how the license is checked and enforced (Sections 2.4, 2.5 and 4.6 of the Terms), and the rules that apply to the software itself. Words defined in the Terms, such as "**Paid Services**", "**Proprietary Materials**", "**Customer Content**" and "**deployment**", have the same meaning here. Fees, taxes, cancellation, liability, governing law and dispute resolution are set by the Terms and are not repeated here.

### 1.3 Acceptance

You accept this Agreement by installing, running or otherwise using the Licensed Software, and by accepting the Terms. If you accept on behalf of a company or other entity, you represent that you have authority to bind it, and "you" means that entity. If you do not agree, do not install or run the Licensed Software. As in Section 1.4 of the Terms, the Licensed Software is for businesses and professional developers, not for consumers.

### 1.4 Order of precedence

If you and we sign a separate written agreement or order form (typically for Enterprise), that document controls over this Agreement and the Terms where they conflict. Otherwise this Agreement and the Terms apply together. [PLACEHOLDER: which document controls if this Agreement and the Terms conflict about the scope of the license; draft position: this Agreement controls on the scope of the license and on how it is checked, and the Terms control on everything else. Section 1.5 of the Terms refers to this placeholder.] The `joobq-pro` shard carries a short proprietary license notice that states the shard is proprietary and refers to this Agreement. [PLACEHOLDER: how customers who received `joobq-pro` under its earlier end-user license agreement (licensor "Azu Toolkit", "Source URL" delivery, Organization, Limited Enterprise, Site and Appliance license types, an audit right in its Section 11.2 and a price cap on liability) move to this Agreement, and which document controls for them until they do.] For JoobQ OSS and the other open-source components described in Section 2.2, the open-source licenses control, as Section 2.2 of the Terms says.

---

## 2. What Is Licensed

### 2.1 The Licensed Software

The "**Licensed Software**" is JoobQ Pro, JoobQUI and the Documentation described below, in the versions we release to paying customers, together with their updates. The SDKs, JoobQ OSS and the other open-source components in Section 2.2 are **not** Licensed Software.

| Component | What it is | Licensed under |
|---|---|---|
| **JoobQ Pro** (the `joobq-pro` shard) | Our commercial Crystal shard that adds event-sourced durable workflows, sagas and other Pro features to JoobQ. It runs only with a valid JoobQ Pro key, a signed token that we issue to your deployment and renew with each license check-in (Section 5). [PLACEHOLDER: how JoobQ Pro is delivered to customers, for example read access to a private repository, or the "Source URL" delivery model of the earlier `joobq-pro` end-user license agreement.] | This Agreement and the Terms |
| **JoobQUI** (the `joobqui-selfhosted` server) | Our licensed operator console and SDK gateway, which you run yourself, in the release Docker images we publish and the Docker Compose files that accompany them, with the Pro features it exposes. | This Agreement and the Terms |
| **Documentation** | The documentation published at {{websiteUrl}}/docs/ and shipped with the software, which we do not mark as open source. | Read and use it for your own internal use of the Licensed Software. [PLACEHOLDER: license of the documentation, for example whether it may be quoted or republished.] |

The Portal at {{portalUrl}} and the license server behind it are services we operate. You do not install them, and the Terms govern your use of them.

### 2.2 What is not covered

This Agreement does **not** cover, and does not restrict your rights in:

- **JoobQ OSS**, the open-source job queue library for Crystal. It is licensed to everyone under the **MIT License** in its repository, and that license is **not affected** by this Agreement or by the Terms. If this Agreement and the MIT License conflict about JoobQ OSS source code, the MIT License controls.
- **The SDKs**, the client libraries we publish for Python, TypeScript, Go, Rust, Ruby, Java, PHP and .NET, which are licensed under the open-source license each package states (MIT, Section 8).
- **Other open-source and third-party components** that are included in or used by the Licensed Software, such as the shards, libraries and base images it is built from. They keep their own licenses, which apply to them instead of this Agreement. Their notices are listed at [PLACEHOLDER: URL of the third-party notices page, and whether the notices also ship inside the Docker image].
- **Customer Content**: your jobs, workflow definitions, payloads, application code and all data in your infrastructure, which stay yours (Section 5.5 of the Terms).

---

## 3. License Grant

### 3.1 Grant

While your subscription is in good standing, we grant you a limited, non-exclusive, non-transferable, non-sublicensable, revocable license to install and run the Licensed Software on infrastructure you own or control, for up to the number of deployments and console accounts of your tier, to operate your own applications and your organization's internal operations, and to make reasonable copies for backup and deployment. This is the license in Section 5.3 of the Terms.

### 3.2 Per deployment, within your plan

The license is granted **per deployment**. A deployment is one logical installation of JoobQUI identified by a single public origin and instance credential, and application replicas that share an origin and instance credential count as one deployment (Section 2.3 of the Terms). Within that:

- you may run the number of deployments your tier includes, plus any extra deployments we have added to your subscription, and no more. Every registered deployment address counts, production or not;
- you must register each deployment through the Portal (Section 2.6 of the Terms);
- the number of console accounts and the deployment limit of each tier are those in Section 2.3 of the Terms, on the pricing page in effect when you subscribed, or in your Enterprise order form, and the software checks the console-account limit against the signed license it receives (Section 5). The deployment limit is checked by the Portal when a server connects and each time it renews its license: deployments beyond the limit, newest first, are not renewed (Section 4.6 of the Terms);
- the number of instances of one deployment running at the same time has the soft limit in Section 2.3 of the Terms; and
- a worker process that joins a deployment with a join token from that deployment's console runs under that deployment's license and is not a deployment of its own [PLACEHOLDER: owner to confirm how joined workers count; Section 2.3 of the Terms does not say].

### 3.3 Who may use it

The license is yours alone. [PLACEHOLDER: whether your affiliates and your contractors may use the Licensed Software on your behalf, and whether the license may be transferred to a successor; the Terms allow assignment only as stated in their Section 10.] You are responsible for everyone who uses it under your license.

### 3.4 Trials and evaluation

[PLACEHOLDER: whether trial or evaluation licenses are offered, their length and limits; the Terms describe only paid tiers.]

### 3.5 Reservation of rights

The Licensed Software is licensed, not sold. We and our licensors keep all rights, title and interest in it, and all rights not expressly granted are reserved (Section 5.2 of the Terms). No license arises by implication, estoppel or otherwise.

---

## 4. Restrictions

### 4.1 What you may not do

This Section applies to the Licensed Software only, not to the SDKs, JoobQ OSS or the other open-source components in Section 2.2. Unless the law, or an open-source license that applies to a specific component, gives you the right regardless of this restriction, you may not, and may not allow anyone else to:

- copy, modify, translate or create derivative works of the Licensed Software, other than configuration and the copies in Section 3.1;
- decompile, disassemble, reverse engineer or try to extract source code or license-verification keys from the Proprietary Materials;
- remove or alter copyright, trademark or other notices;
- sell, rent, lease, sublicense or provide the Licensed Software to third parties as a hosted service, or on a managed or resale basis;
- use the Licensed Software on more deployments than your license allows, or share a deployment's credentials between unrelated organizations; or
- use the JoobQ name or logos without our written consent.

### 4.2 Circumventing the license check

You may not circumvent, disable, block, spoof, replay or alter the license check, the check-ins described in Section 5, the signature verification of licenses and Pro keys, or the usage limits of your license. In particular, you may not:

- forge, edit or reuse a license, an entitlement or a JoobQ Pro key, or use one issued to another organization or deployment [PLACEHOLDER: counsel to confirm; this restriction goes beyond Section 5.4 of the Terms];
- copy a deployment's data volume, installation key or credentials so that the same deployment runs as another deployment [PLACEHOLDER: counsel to confirm; this restriction goes beyond Section 5.4 of the Terms];
- replace the public keys the software trusts, or use a build with licensing switched off or its keys replaced (a development or test build) for production use [PLACEHOLDER: counsel to confirm; this restriction goes beyond Section 5.4 of the Terms]; or
- use the Licensed Software with a license or key we did not issue to you.

### 4.3 Competing products and benchmarks

Section 3.7 of the Terms, which bars building a competing licensing or workflow product by copying our proprietary code or images, applies to the Licensed Software. [PLACEHOLDER: whether you may publish benchmark or performance results about the Licensed Software; the Terms say nothing about it.]

### 4.4 Open-source rights are unaffected

Nothing in this Section restricts the SDKs, JoobQ OSS or the other components in Section 2.2, or what the MIT License or another open-source license gives you in a component it covers.

### 4.5 Breach of this Section

[PLACEHOLDER: counsel to confirm whether a breach of this Section 4, including the parts that go beyond Section 5.4 of the Terms, counts as a breach of Section 5.4 of the Terms for the uncapped liability of Section 6.5, the indemnity of Section 6.6(c) and the immediate termination of Section 8 of the Terms; draft position: it does.]

---

## 5. License Verification and Enforcement

### 5.1 Connecting a deployment

A JoobQUI server must be connected to a license before it serves the console. You connect it in one of two ways, both described in the documentation: by **device code**, where the server asks the Portal for a short user code and an administrator of your organization approves that code in the Portal while the server waits for the answer; or by **enrollment token**, for unattended installs, a secret you create in the Portal, with a limited lifetime and number of uses. When it connects, the server sends the Portal the deployment's public address, a name or label, its software version and the **public key** of an Ed25519 key pair that the server generates. The matching private key stays in the server's encrypted settings file in its own data directory, and is never sent to us. The Portal returns a signed license, which the server accepts only if it verifies against the public keys built into the release software and was issued for that deployment's address.

### 5.2 Signed licenses and Pro keys

Your tier, console-account limit, deployment limit, single sign-on entitlement and paid-through date are carried in a **signed license**. JoobQ Pro verifies a separate, signed **Pro key** that the license server issues to your deployment and renews with each check-in. By default a Pro key is valid for about eight days and never beyond your paid-through date plus the seven-day grace period of Section 4.7 of the Terms (Section 4.6 of the Terms). Both are verified on your own server, against keys built into the software, so verification does not depend on trusting the network.

### 5.3 Check-ins

After connecting, JoobQUI checks in with the license server at {{portalUrl}} over HTTPS when it starts and then about every 15 minutes. Each check-in is signed with the deployment's installation key and also carries the deployment's credentials, so a credential that leaks on its own cannot be used from another server. What a check-in sends and receives is set out in Section 2.4 of the Terms and Section 1.2(c) of the [Privacy Policy](/privacy), and is limited to license and usage metadata. If the server's clock differs from ours, it adjusts the time it signs with so that clock drift alone does not cost you the license.

### 5.4 If the license server cannot be reached

A server that has already checked in successfully keeps its last verified license for a grace period of about seven days from its last successful check-in, on the conditions in Section 2.5 of the Terms: it applies only while your paid-through date has not passed, only when our server cannot be reached or gives no valid answer, and not at all to a server that has never checked in or that we have refused. The period is measured by the running process on a monotonic clock, so changing the host's clock does not extend it. It is a continuity measure and not an extension of your subscription.

### 5.5 Unpaid renewals

If a renewal payment fails, the license server keeps your license active for seven days, the payment grace period in Section 4.7 of the Terms, counted from the start of the unpaid period and not extended by repeated payment events; a refund or a dispute has no grace period.

### 5.6 When the license lapses

Section 4.6 of the Terms lists when a license lapses. When it does, the software behaves as follows:

- **The console locks.** The JoobQUI management API and its metrics endpoint answer with HTTP **402** (`paid_license_required`). Single sign-on routes answer 402 (`sso_upgrade_required`) if your tier does not include single sign-on. Calls that need JoobQ Pro answer 402 (`pro_required`) without a Pro entitlement.
- **Some routes stay open** so that you can fix the problem: the license status, the capabilities and OpenAPI documents, sign-in, account, user and token routes, the Settings routes and the routes for worker join tokens.
- **Your applications keep running.** The SDK gateway authenticates with its own token and does not depend on the license check, so your workers and producers keep enqueuing and processing jobs, and JoobQ Core keeps running. We do not stop your production workloads because of a billing problem.
- **JoobQ Pro stops.** Pro features end for your workers when the Pro key expires without renewal, or at once when the license server tells your deployment that its license has lapsed or that the deployment is disabled.
- **Your data is untouched.** We do not delete, lock or read your data, which is in your infrastructure.
- **Reactivation.** The server keeps checking in, and the console unlocks at the next successful check-in after your subscription is back in good standing.

### 5.7 Limits we monitor

We use the check-ins to compare your use with your license: the number of deployments, and the number of instances of one deployment, counted by the distinct instance identifiers that checked in within the last hour. Above the soft limit in Section 2.3 of the Terms we flag the license, may notify your account administrators by email and, where we have switched enforcement on, may withhold the JoobQ Pro key from the extra instances. We may also suspect a copy of a deployment from its check-ins. We do not otherwise stop your instances.

### 5.8 No other remote access

Apart from connecting a deployment (Section 5.1: the device-code requests to `/v1/licensing/device/authorize` and `/v1/licensing/device/token`, or the enrollment request to `/v1/licensing/enroll`), disconnecting it, the check-ins (Section 5.3) and the sign-in of people with their Portal account ("Sign in with JoobQ", an OAuth authorization-code flow with PKCE: the requests to `/oauth/token`, `/oauth/introspect` and `/oauth/revoke`, a separate step from connecting a deployment even though the setup page uses the same label for it; what it sends is in Section 1.2(c-bis) of the [Privacy Policy](/privacy)), the Licensed Software does not contact us. We do not access your deployment, your Redis or PostgreSQL, or your jobs (Section 3.6 of the Terms).

---

## 6. Updates and Versions

### 6.1 Updates

While your subscription is in good standing you may install the releases we publish, including security fixes. Releases are published as version-tagged Docker images. Use a pinned version tag in production: the `latest` tag changes without notice and is meant for trials. We generally support the current release and [PLACEHOLDER: supported releases, for example the previous minor release] (Section 3.4 of the Terms). You are responsible for applying updates in reasonable time.

### 6.2 Compatibility

An SDK works with a JoobQUI server of its own version or later, and some changes need every process upgraded in order: the server first, then the workers. The upgrade guide in the documentation says which. We may add, change or remove features of the Licensed Software, subject to Sections 4.5 and 9 of the Terms.

### 6.3 Support

Support for the Licensed Software is described in Section 10 of the Terms, on the pricing page or in your order form.

---

## 7. Data

### 7.1 We do not receive your job data

The Licensed Software runs in your infrastructure, and **it never sends us your job data**: not your jobs, queues, workflow histories or event logs, job arguments, payloads or results, database or Redis connection strings, encryption keys, session secrets, or API and SDK tokens (Section 2.4 of the Terms and Section 1.1 of the [Privacy Policy](/privacy)); the only credentials that reach us are ones that we issued: the enrollment token used to connect a deployment, the deployment's client identifier and secret, which the server presents on every check-in and every sign-in request, and the access token of a "Sign in with JoobQ" session, which the server sends us to be validated (Sections 1.1, 1.2(c) and 1.2(c-bis) of the Privacy Policy). The data it does send is the connection data described in Section 5.1 and the license and usage metadata described in Section 5.3, both set out in Section 1.2(c) of the Privacy Policy, which also explains how we use it and your rights.

### 7.2 Your data and ours

Customer Content stays yours (Section 5.5 of the Terms). The license and usage metadata described in the Terms belongs to us and is used as Section 5.7 of the Terms and the Privacy Policy say.

---

## 8. SDK Terms

### 8.1 SDK licenses

Each SDK package (Python, TypeScript, Go, Rust, Ruby, Java, PHP and .NET) includes a `LICENSE` file and registry metadata that state the **MIT License**, and that license, not this Agreement, governs your use, copying, modification and redistribution of the SDK code. The SDKs contain no license check of their own. If a package states a different license, that package's license controls it.

### 8.2 Using SDKs with JoobQUI

The SDKs connect to the SDK gateway of a JoobQUI server, which is part of the Licensed Software and is licensed to you under this Agreement. An SDK worker or producer runs inside your application and acts under your deployment's license. Some gateway calls, such as batches and shared rate limits, need a JoobQ Pro entitlement and answer 402 (`pro_required`) without one. Your SDK token is a credential for your deployment, and Section 3.3 of the Terms makes you responsible for keeping it secret and for revoking it.

### 8.3 Other rights

This Section gives you no right to our trademarks, and no right to the Licensed Software, which this Agreement licenses separately.

---

## 9. Audit and Compliance

### 9.1 Your records

[PLACEHOLDER: whether you must keep records of the deployments and instances you run, and tell us of use beyond your license, for counsel and the owner to decide; the Terms impose no such duty.] If you need more deployments, write to [{{billingEmail}}](mailto:{{billingEmail}}) and we can add them to your subscription (Section 4.2 of the Terms); Pro and Enterprise include unlimited console accounts (Section 2.3 of the Terms).

### 9.2 Verification

We verify your use through the check-ins described in Section 5. [PLACEHOLDER: whether we may also audit your use by request, by whom, how often, at whose cost, and what follows if an audit shows use beyond your license, for counsel and the owner to decide; the Terms contain no audit clause.]

### 9.3 Use beyond your license

Use beyond your license is a breach of Section 4.1 of this Agreement, and Section 4.5 applies to it. We may treat it under Section 8 of the Terms. [PLACEHOLDER: charges owed for past use beyond the license, for example the fees for the extra deployments for the period of use.]

---

## 10. Term and Termination

This Agreement applies from when you accept it until the license ends. The license ends, and may be suspended, in the cases in Section 4.6 and Section 8 of the Terms. On termination you must stop using and delete the Licensed Software (not the SDKs, JoobQ OSS or the other open-source components in Section 2.2, which you keep under their own licenses), though your own data in your infrastructure remains yours and is unaffected. Sections 1, 2.2, 4 (as to use before termination), 7, 8.1, 9, 11, 12, 13 and 14 of this Agreement survive, together with the sections of the Terms that Section 8 of the Terms lists.

---

## 11. Warranty Disclaimer and Limitation of Liability

The Licensed Software is provided "as is" and "as available". The disclaimers in Section 6.1 of the Terms, the allocation of responsibility for your infrastructure and data in Sections 3 and 6.2 of the Terms, the exclusion of damages and the cap in Sections 6.3 and 6.4 of the Terms, the exceptions in Section 6.5, and the indemnities in Sections 6.6 and 6.7 apply to this Agreement and to the Licensed Software as if they were set out here in full, and are not changed by anything in this Agreement. Open-source components are provided under their own licenses and disclaimers.

---

## 12. Export Controls

You will comply with the export-control and sanctions laws that apply to the Licensed Software, including those of the United States, as Section 10 of the Terms says. You may not download, export or re-export the Licensed Software to a country or person that is embargoed or on a restricted-party list, or for a use that is prohibited [PLACEHOLDER: counsel to confirm; Section 10 of the Terms states the compliance duty and the restricted-party representation but no download restriction]. The Licensed Software uses cryptography. [PLACEHOLDER: export classification of the Licensed Software, for example an ECCN, and any license exception relied on.]

---

## 13. U.S. Government End Users

The Licensed Software and its documentation are "commercial computer software" and "commercial computer software documentation" as those terms are used in 48 C.F.R. 12.212 and 48 C.F.R. 227.7202. If you are, or are acting for, a U.S. government agency, you receive only the rights this Agreement gives to all other customers, and the Licensed Software is licensed to you only as commercial items. [PLACEHOLDER: counsel to confirm the U.S. government end user clause.]

---

## 14. General

- **Changes.** We may update this Agreement as Section 9 of the Terms describes, on at least 30 days' notice of a material change.
- **Governing law and disputes.** Section 7 of the Terms applies, including its governing law of **{{governingState}}**, the informal resolution step, and the arbitration and class-action waiver.
- **Assignment, notices, severability and the rest.** The provisions of Section 10 of the Terms apply to this Agreement.
- **Entire agreement.** This Agreement, the Terms, the [Acceptable Use Policy](/acceptable-use), the pricing page in effect when you purchase, the [Privacy Policy](/privacy), the [Cookie Policy](/cookies), the [Data Processing Addendum](/dpa) (for personal data in support material) and any order form are the entire agreement about the Licensed Software. If a provision of this Agreement is unenforceable, the rest remains in effect.
- **Third-party notices.** See Section 2.2.

---

## 15. Contact

- {{companyName}}, {{mailingAddress}}
- Legal: [{{contactEmail}}](mailto:{{contactEmail}})
- Billing and licensing: [{{billingEmail}}](mailto:{{billingEmail}})
- Security: [{{securityEmail}}](mailto:{{securityEmail}})
