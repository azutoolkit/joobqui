> **Architectural notice: self-hosted software.** Read this first if you review JoobQ for security or legal.
>
> - **Your data plane is yours.** JoobQ, JoobQ Pro and JoobQUI run entirely in infrastructure that you operate: your compute, your Redis, your PostgreSQL, your network. We host none of it and have no access to it.
> - **We never receive your workloads.** {{companyName}} does not host, receive, inspect, back up or process your jobs, queues, workflow histories, payloads, results or production databases ("**Self-Hosted Workload Data**"). For running the software we are **not** a processor, because that data never reaches us.
> - **Licensing is verified in your server, and it checks in.** The license and the Pro key are signed tokens that your server verifies against public keys built into it. The Pro key is checked offline: no call to us is made when a job or a workflow runs. Separately, a licensed server checks in with **app.joobq.io** about every 15 minutes and sends license and usage metadata only: its address, its version, an instance identifier, the number of active console users, the number of registered workers and the JoobQ Pro features in use. It sends nothing from your jobs, queues or databases. Section 2.4 of the [Terms](/terms) describes the check-in.
> - **Account and billing data is our own controller data.** Your Portal account, your organization and its members, the license check-in and your billing records are handled by us as an independent controller under the [Privacy Policy](/privacy); payments are processed by Stripe.
> - **What this addendum covers.** The processor terms below apply **only** when you choose to send us personal data in a support request: a ticket, a diagnostic log, a stack trace or a configuration snippet ("**Support Data**").

## 1. Definitions and Incorporation

### 1.1 Parties and incorporation

This Data Processing Addendum (the "**DPA**") is between **{{companyName}}**, a {{formationState}} {{entityType}} ("**JoobQ**", "**we**", "**us**", "**our**"), and the person or organization that has accepted our [Terms of Service](/terms) (the "**Terms**") ("**Customer**", "**you**", "**your**"). It is incorporated by reference into the Terms and the [License Agreement](/license) (together, the "**Agreement**") and applies whenever we process Support Data that is subject to Data Protection Law. No signature is needed for it to apply; Section 11.2 says how to get a signed copy.

### 1.2 Three kinds of data

- "**Support Data**" is personal data contained in material that you voluntarily send to JoobQ support, such as the text of a support request, logs, stack traces, screenshots and configuration snippets. **This DPA covers Support Data and nothing else.**
- "**Self-Hosted Workload Data**" is everything that your deployments store or process in your infrastructure: jobs, queues, workflow histories and event logs, job arguments, payloads and results, the contents of your Redis and PostgreSQL instances, your connection strings, keys and tokens, and the personal data of your own end users inside any of them. **It is excluded from this DPA**, because we do not receive it (Section 2).
- "**Account Data**" is the data we handle as a controller: your Portal account and organization, its members and their roles, sign-in to your deployments with "Sign in with JoobQ", the license check-in, billing records, the logs of our Sites and Portal, and our correspondence with you about your account. **The [Privacy Policy](/privacy) governs it**, not this DPA.

### 1.3 Other terms

Words defined in the Terms, such as "**Paid Services**", "**Portal**", "**Sites**", "**Customer Content**", "**Self-Hosted Software**" and "**deployment**", have the same meaning here. "**Data Protection Law**" means the laws on the protection of personal data that apply to the processing of Support Data, including Regulation (EU) 2016/679 (the "**GDPR**"), the GDPR as it forms part of the law of the United Kingdom (the "**UK GDPR**"), the Swiss Federal Act on Data Protection (the "**FADP**") and the California Consumer Privacy Act as amended by the California Privacy Rights Act (the "**CCPA**"). "**Personal data**", "**controller**", "**processor**", "**data subject**", "**supervisory authority**", "**service provider**", "**sell**" and "**share**" have the meanings those laws give them. A "**Subprocessor**" is a processor that we engage to process Support Data. A "**Personal Data Breach**" is a breach of security that leads to the accidental or unlawful destruction, loss, alteration, unauthorized disclosure of, or access to, Support Data in our possession or control.

### 1.4 Order of precedence

If this DPA and the rest of the Agreement conflict about the processing of Support Data, this DPA controls on that processing. If the Standard Contractual Clauses (Section 9) apply and conflict with this DPA, they control. If you and we sign a separate agreement or order form, Section 1.5 of the Terms applies.

---

## 2. Scope and Exclusion of Self-Hosted Infrastructure

### 2.1 What we are a processor for

We act as your **processor** (and as your **service provider** under the CCPA) only for Support Data, and only to answer the support request it came with. For Account Data we are a controller. For Self-Hosted Workload Data we are neither a controller nor a processor.

### 2.2 Your infrastructure is yours

You alone control and are responsible for your self-hosted deployments: where they are hosted, how they are secured and encrypted, who has access, how they are backed up and restored, their availability, their recovery time and recovery point objectives, and their compliance with the laws that apply to the data you put in them (Sections 3.1 to 3.5 and 6.2 of the Terms). We do not access your deployments (Section 3.6 of the Terms), and nothing in this DPA makes us responsible for the security or the processing of Self-Hosted Workload Data. A security incident in your infrastructure is outside this DPA.

---

## 3. Data Minimization and Sanitization

### 3.1 Sanitize before you send

Before you send logs, dumps, crash reports, screenshots or configuration to JoobQ support, you will remove, mask or redact personal data, credentials, cryptographic keys, tokens and production queue payloads, as far as the material stays useful for the question you ask. A support request almost never needs real personal data: a stack trace, a version and a configuration without its secrets is usually enough.

### 3.2 Prohibited Sensitive Data

You will not send us through any support channel: special categories of personal data under Article 9 of the GDPR or data about criminal convictions and offences; protected health information under HIPAA; payment card numbers or other cardholder data under PCI DSS; or government-issued identification numbers ("**Prohibited Sensitive Data**"). JoobQ is not a business associate under HIPAA and support channels are not built for such data.

### 3.3 Our right to purge

If a submission contains Prohibited Sensitive Data or unredacted secrets, we may delete it at once and for good, without liability to you, and ask you to send a sanitized version. We will tell you when we do.

---

## 4. Our Obligations as Processor

These obligations apply to Support Data only.

### 4.1 Documented instructions

We process Support Data only on your documented instructions, which are: to diagnose, troubleshoot and resolve the support request you sent it with, this DPA, and any further written instruction that we accept. We also process it where the law requires us to, and will tell you before we do unless the law forbids it. We will tell you if we believe an instruction breaches Data Protection Law. Where the Terms allow a wider use of support material, this DPA controls: we do not use Support Data to improve our products or for any purpose of our own.

### 4.2 Confidentiality

Everyone we authorize to handle Support Data is bound by a written duty of confidentiality, and access is limited to the people who need it to answer your request.

### 4.3 Security

We maintain the technical and organizational measures in Annex II, which are designed to protect Support Data against a Personal Data Breach and are appropriate to its limited and incidental nature (Article 32 of the GDPR). They cover our own workstations, accounts and support channels, not your infrastructure. No system is perfectly secure.

### 4.4 Data-subject requests

Support Data comes from your systems, so you can normally answer a data subject's request yourself. If a data subject contacts us about Support Data and we can tell that it concerns you, we will pass the request to you promptly and will not answer it ourselves, except to say that we have passed it on. If you cannot fulfil a request without us, we will give you reasonable help, taking into account how little Support Data we hold.

### 4.5 Impact assessments and consultation

We will give you reasonable help, taking into account the nature of the processing and the information we have, with data-protection impact assessments and consultations with a supervisory authority that concern Support Data.

### 4.6 Bespoke work

The help in Sections 4.4 and 4.5 is free where it takes reasonable effort. If you ask for legal or compliance work beyond that, such as custom reports or contract reviews, we may charge our reasonable costs after telling you the amount.

---

## 5. Deletion and Retention

We delete or irreversibly anonymize Support Data, including attachments and logs, within **30 days** after the support request it belongs to is resolved or closed, and sooner if you ask us to in writing. We keep it longer only where a law requires us to, and then only for that purpose. We may keep the record that a request existed and how it was resolved, without the Support Data, as part of our correspondence with you under the Privacy Policy. Copies in a Subprocessor's backups are overwritten on that provider's normal cycle.

---

## 6. Personal Data Breach Notification

We will notify you without undue delay, and in any case within **72 hours** after we confirm a Personal Data Breach, by email to the address the support request came from and to your organization's administrators. The notice will say, as far as we then know, what happened, the categories and approximate number of data subjects and records concerned, the likely consequences, and what we have done or propose to do about it; we will add to it as we learn more. We will take reasonable steps to contain and investigate the breach. Our notice is not an admission of fault or liability. Security incidents in your own infrastructure, including your deployments of the Self-Hosted Software, are yours to detect and handle and are outside this Section.

---

## 7. California

For Support Data that is personal information under the CCPA, we act as your **service provider** and certify that we understand and will comply with the following. We will not:

- **sell** or **share** the personal information;
- retain, use or disclose it for any purpose other than providing technical support under the Agreement, including for any commercial purpose of our own;
- retain, use or disclose it outside the direct business relationship between you and us; or
- combine it with personal information that we receive from other sources or collect ourselves, except as the CCPA permits a service provider to do.

We will give the personal information the level of privacy protection the CCPA requires, tell you if we decide we can no longer meet these obligations, and let you take reasonable and appropriate steps to stop and remedy any unauthorized use. Your rights under Section 10 are the means by which you may check our compliance.

---

## 8. Subprocessors

### 8.1 Authorization

You give us general written authorization to engage the Subprocessors in Annex III to process Support Data, and to engage others as Section 8.2 says. We engage each Subprocessor under a written contract that requires it to protect the data and to use it only to provide its service to us, and we remain responsible to you for what our Subprocessors do with Support Data.

### 8.2 New Subprocessors

Before a new Subprocessor starts to handle Support Data, we will give at least **30 days'** notice by updating Annex III of this page and our [Subprocessor List](/subprocessors), and by email to your organization's administrators.

### 8.3 Objections

You may object to a new Subprocessor on documented data-protection grounds within the notice period, by writing to [{{privacyEmail}}](mailto:{{privacyEmail}}). We will work with you in good faith to resolve the objection. If we cannot within **15 days**, your sole and exclusive remedy is to stop sending us Support Data; and where you bought support separately under an order form, you may end that support and receive a refund of the prepaid fees for the unused part of its term.

---

## 9. International Transfers

### 9.1 Where Support Data is processed

JoobQ is established in the United States, and Support Data is processed in the United States and in the locations Annex III gives for each Subprocessor.

### 9.2 European Economic Area

Where Support Data that is subject to the GDPR is transferred to us in a country without an adequacy decision, the Standard Contractual Clauses in the annex to Commission Implementing Decision (EU) 2021/914 (the "**SCCs**") are incorporated into this DPA by reference and apply as follows:

- **Module Two** (controller to processor) applies; where you act as a processor for someone else, **Module Three** (processor to processor) applies instead. You are the data exporter and JoobQ is the data importer.
- **Clause 7** (docking clause) applies.
- **Clause 9**: Option 2 (general written authorization), with the 30 days' notice of Section 8.2.
- **Clause 11**: the optional language on an independent dispute-resolution body does not apply.
- **Clause 17**: Option 1; the SCCs are governed by the law of Ireland.
- **Clause 18(b)**: the courts of Ireland.
- **Annex I** of the SCCs is Annex I of this DPA; **Annex II** is Annex II; **Annex III** is Annex III. The competent supervisory authority is the one that Clause 13 identifies for you.

### 9.3 United Kingdom

Where the transfer is subject to the UK GDPR, the International Data Transfer Addendum to the EU Commission Standard Contractual Clauses issued by the Information Commissioner (version B1.0) is incorporated by reference. Its Tables 1 to 3 are completed with the parties, the selections of Section 9.2 and the Annexes of this DPA; in Table 4, either party may end the Addendum as its Section 19 provides.

### 9.4 Switzerland

Where the transfer is subject to the FADP, the SCCs apply with these changes: references to the GDPR are read as references to the FADP; the competent supervisory authority is the Federal Data Protection and Information Commissioner; references to a "Member State" do not prevent data subjects in Switzerland from suing for their rights at their habitual residence; and the SCCs are governed by the law of Switzerland for transfers that are subject only to the FADP.

### 9.5 Requests from public authorities

If a public authority asks us to disclose Support Data, we will tell you promptly unless the law forbids it, challenge a request that we believe is unlawful, and disclose only the minimum that the law requires.

---

## 10. Audits and Liability

### 10.1 Documentation first

We will give you the information that Data Protection Law requires to show that we comply with this DPA. Your audit right is met first by this page and its Annexes, our written security documentation, and our written answers to a reasonable security questionnaire, at most once in any 12-month period. We hold no third-party audit report or certification, and we do not claim one.

### 10.2 Further inspection

You may ask for an inspection beyond Section 10.1 only after a confirmed Personal Data Breach, or where a supervisory authority with authority over you requires it. An inspection needs 30 days' prior written notice (less where the authority requires it); takes place during our normal business hours and without disrupting our engineering work; is covered by a confidentiality agreement; gives no access to any other customer's information or to our source code; and is at your cost, including our reasonable time and out-of-pocket expenses. The rights of supervisory authorities and of data subjects under the SCCs are not limited by this Section.

### 10.3 Liability

Each party's total liability arising out of or related to this DPA, including the SCCs as between the parties, is subject to the exclusions and the cap in Sections 6.3 to 6.5 of the Terms and counts toward that cap: this DPA creates no separate, additional or uncapped liability. This Section does not limit a data subject's rights against either party under Data Protection Law or the SCCs.

---

## 11. Term, Signed Copies and Changes

### 11.1 Term

This DPA applies from the first time you send us Support Data and for as long as we hold any, and ends when we have deleted it under Section 5. If a provision is unenforceable, the rest stays in effect.

### 11.2 Signed copies

This DPA applies without a signature. If your organization needs a signed copy, email [{{privacyEmail}}](mailto:{{privacyEmail}}) with your organization's legal name and address, the name and title of your signatory and your privacy contact. A signed copy has the same terms as this page.

### 11.3 Changes

We may update this DPA. We post the new version at **joobq.io/dpa** and change the "Last updated" date; for a material change we notify account holders at least **30 days** before it takes effect, as Section 9 of the Terms describes. A change to Annex III follows Section 8.2. A signed copy changes only in writing.

### 11.4 Governing law

Apart from the SCCs, which have their own governing law (Section 9), this DPA is governed as Section 7 of the Terms provides.

---

## 12. Contact

- **{{companyName}}**, a {{formationState}} {{entityType}}
- Privacy and data-protection requests, objections and signed copies: **[{{privacyEmail}}](mailto:{{privacyEmail}})**
- Support: **[{{supportEmail}}](mailto:{{supportEmail}})**

---

## Annex I: Details of the Processing

This Annex is also Annex I of the SCCs where they apply.

**A. Parties**

| | Data exporter | Data importer |
|---|---|---|
| **Who** | The Customer: the person or organization that accepted the Terms, at the address and with the contact it gave in its Portal account or its support request | {{companyName}}, a {{formationState}} {{entityType}}, United States; contact [{{privacyEmail}}](mailto:{{privacyEmail}}) |
| **Role** | Controller (or processor for a third party) | Processor, for Support Data only |
| **Activity** | Operating self-hosted JoobQ software and asking for technical support | Answering technical support requests about self-hosted JoobQ software |
| **Signature and date** | Acceptance of the Terms | Publication of this DPA |

**B. Description of the transfer**

| Item | Description |
|---|---|
| **Subject matter and nature** | Receiving, storing, reading and analysing material sent with a support request, to troubleshoot, debug and resolve developer support inquiries about self-hosted JoobQ software; then deleting it. |
| **Purpose** | Technical support, and nothing else. |
| **Duration and retention** | While the support request is open, plus up to 30 days until deletion (Section 5). |
| **Frequency** | Occasional: once per support request, when you choose to send material. |
| **Data subjects** | Your developers, engineers and other personnel who contact support; and, only if your material happens to include them, your own end users. |
| **Categories of personal data** | Names and email addresses of the people who write to us; IP addresses, host names and system metadata; and incidental identifiers contained in the stack traces, logs or snippets you choose to send. |
| **Special categories of data** | **None. Prohibited by Section 3.2.** |
| **Subprocessor transfers** | As Annex III describes, for the same purpose and duration. |

**C. Competent supervisory authority.** The supervisory authority that Clause 13 of the SCCs identifies for the data exporter.

---

## Annex II: Technical and Organizational Measures

These measures apply to Support Data in our possession, on our own workstations, accounts and support channels. Your deployments are secured by you.

| Area | Measure |
|---|---|
| **Devices** | Support Data is opened only on company-managed workstations with full-disk encryption, a supported and patched operating system and a locking screen. |
| **Accounts** | Multi-factor authentication on the email, source-control, hosting and administrative accounts through which Support Data can be reached. |
| **In transit** | TLS 1.2 or later for email delivery between us and our mail provider and for access to the mailbox. Email crosses the internet between mail servers and its encryption on that path also depends on your mail provider, which is one reason to sanitize what you send (Section 3). |
| **At rest** | Encryption at rest as provided by our mail provider and by our devices' disk encryption. |
| **Access** | Least privilege: only the maintainers who answer support can read support mail. |
| **Use** | Support Data is never placed in a public repository, issue tracker or dataset, and is never used to train machine-learning models. |
| **Retention** | Deletion within 30 days of the closing of the request (Section 5). |
| **People** | A written duty of confidentiality for everyone with access (Section 4.2). |
| **Incidents** | Investigation and notice as Section 6 says. |

---

## Annex III: Authorized Subprocessors

**Subprocessors for Support Data**

| Subprocessor | What it does | Support Data involved | Location |
|---|---|---|---|
| **IONOS** (IONOS Inc. and its affiliate IONOS SE) | Hosts the mailbox behind [{{supportEmail}}](mailto:{{supportEmail}}), where support requests arrive and are stored | The support messages you send and their attachments | United States and Germany |

**Not Subprocessors for Support Data**

These providers handle Account Data under the Privacy Policy and do not receive Support Data. They are listed so that this page and the [Subprocessor List](/subprocessors) agree.

| Provider | What it does | Role |
|---|---|---|
| **Stripe, Inc.** (and its affiliates) | Checkout, subscriptions, invoices, tax calculation and fraud screening | Handles billing data for us and as a controller in its own right; receives no Support Data |
| **Render Services, Inc.** | Hosts the Sites, the Portal and the license server with its database | Our processor for Account Data; receives no Support Data |
| **Postmark** | Delivers the Portal's transactional email (verification, password resets, invitations, license notices) | Our processor for Account Data; receives no Support Data |
