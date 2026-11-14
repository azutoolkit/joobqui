## 1. Introduction and Scope

### 1.1 What this addendum is

This Data Processing Addendum (the "**DPA**") is intended to be between **{{companyName}}**, a {{formationState}} {{entityType}} with its mailing address at {{mailingAddress}} ("**JoobQ**", "**we**", "**us**", "**our**"), and the person or organization that has accepted our [Terms of Service](/terms) (the "**Terms**") for the Paid Services ("**Customer**", "**you**", "**your**"), where it applies to that Customer (Section 12.1). It sets out the data-protection terms that apply where JoobQ processes personal data on the Customer's behalf under the GDPR, the UK GDPR, the California Consumer Privacy Act as amended by the CPRA (the "**CCPA**"), and other data-protection laws that apply to that processing (together, "**Data Protection Law**").

**This page is a summary of those terms.** A customer's counsel may need a signed copy, and Section 12 explains how to ask for one. It is not legal advice, and counsel confirms the final text.

### 1.2 Honest scope: what this DPA is and is not about

JoobQ is infrastructure software that you run in your own network. **We never receive your jobs, queues, workflow histories, job arguments, payloads or results, or the personal data of your own end users inside them** (Section 1.1 of the [Privacy Policy](/privacy); Sections 3.5 and 6.2 of the Terms; Section 7.1 of the [License Agreement](/license)). For that data you are the controller or business, and we are not a processor, because we do not receive it. This DPA does not change that.

For the account, billing and license data described in the Privacy Policy, **we are the controller** (GDPR) or **business** (CCPA). Section 2 explains the small area in which we act as a **processor** for you. Everything in this DPA is limited to that area, except where Sections 2.1 and 8 say otherwise.

### 1.3 Defined terms

Words defined in the Terms, such as "**Paid Services**", "**Portal**", "**Sites**", "**Customer Content**", "**Self-Hosted Software**" and "**deployment**", have the same meaning here. "**Personal Data**", "**controller**", "**processor**", "**data subject**", "**supervisory authority**", "**service provider**" and "**contractor**" have the meanings Data Protection Law gives them. "**Subprocessor**" is a processor that we engage to process Customer Personal Data. A "**Security Incident**" is a breach of security that leads to the accidental or unlawful destruction, loss, alteration, unauthorized disclosure of, or access to, Customer Personal Data in our care. "**Customer Personal Data**" is defined in Section 2.2.

### 1.4 Order of precedence

Where this DPA applies to you (Section 12.1), it is part of the agreement between you and us about the Paid Services and applies together with the Terms and the Privacy Policy. If this DPA and the Terms conflict about the processing of Customer Personal Data, this DPA controls on that processing. If the Standard Contractual Clauses (Section 8) apply and conflict with this DPA, they control. If you and we sign a separate order form or agreement, Section 1.5 of the Terms applies. Sections 6.1 to 6.5 of the Terms (disclaimers, exclusions of damages and the cap), Section 6.6 of the Terms (indemnities) and Section 7 of the Terms (governing law of **{{governingState}}**, informal resolution and arbitration) apply to this DPA, except for the Standard Contractual Clauses, which follow their own governing law. [PLACEHOLDER: counsel to decide whether the liability cap in Section 6.4 of the Terms applies in full to this DPA, as the draft says, or whether data-protection liability gets its own cap or an exception in Section 6.5 of the Terms; customers' counsel commonly challenge this. Section 1.5 of the Terms does not list the DPA in its order of precedence yet, and neither does the entire-agreement clause in Section 10 of the Terms; see Section 12.1.]

---

## 2. Roles of the Parties

### 2.1 JoobQ as controller

Except for the Covered Processing (Section 2.2), we determine the purposes and means of processing the data described in Sections 1.2(a) to (e) of the Privacy Policy, for the purposes in Section 2 of that policy: your Portal account and organization information, payment and billing information, the license check-in, the information our Sites and Portal log, and our communications with you. For that data, outside the Covered Processing, we are a **controller** (and a **business** under the CCPA), the Privacy Policy governs, and the processor terms of this DPA (Sections 4 to 7, 9 and 10) do not apply to it. Each of us handles it as a controller in its own right. Section 8 applies to any transfer of it that needs a transfer mechanism. [PLACEHOLDER: counsel to confirm that the Standard Contractual Clauses for transfers of this data from a customer in the EEA or the United Kingdom to us are Module One (controller to controller), and whether a transfer exists at all when the individual enters the data in the Portal directly.]

### 2.2 JoobQ as processor: the Covered Processing

We act as your **processor** (and as your **service provider** under the CCPA) only for personal data that we process on your behalf and on your documented instructions in providing the Paid Services, which is limited to the following ("**Customer Personal Data**"):

1. **Support materials.** Material that you choose to send us in a support request or an email, such as logs, screenshots or a payload sample, that contains personal data (Sections 1.1 and 1.2(e) of the Privacy Policy; Sections 3.6 and 5.5 of the Terms). We use it only to respond to you, as Section 5.5 of the Terms says. This is narrower than Section 3.6 of the Terms, which also lets us use support material to provide support and improve the Paid Services; for a Customer to whom this DPA applies, this DPA prevails on that point (Section 1.4). [PLACEHOLDER: counsel to confirm this narrower use, or to align Section 3.6 of the Terms and this item.]
2. **Administration of your organization and sign-in to your deployments.** When your administrators add a member to your organization in the Portal, change a member's role (viewer, operator or admin) or remove a member, and when a person signs in to your self-hosted console with "Sign in with JoobQ", we carry out those instructions and authenticate that person to your deployment. The personal data involved is the person's Portal account identifier, email address, username and role in your organization, your organization and deployment identifiers, the token and session records that the sign-in creates, and the entries in your organization's audit trail that record these actions (Sections 1.2(a) and 1.2(c-bis) of the Privacy Policy). Your administrators decide who is a member of your organization and with what role (the role sets what a person may do there); membership determines who may sign in to your organization's deployments, and we act on those decisions.

For the data in item 2, we remain the controller for what we do for our own purposes under Section 2 of the Privacy Policy, such as security, fraud prevention, license validation and billing; we are your processor only for carrying out your instructions. [PLACEHOLDER: owner and counsel to decide whether item 2 is processing on the Customer's behalf, as the draft says, or whether the Privacy Policy position (we are the controller of Portal account data, Section 1.2(a) and the controller statement in its introduction) means that the only processor activity is item 1. If it is only item 1, Section 3 is shorter and the DPA is correspondingly narrow. Sections 2.1 and 2.2 must be reconciled together by counsel, and the "Our role" paragraph of the Privacy Policy kept in step with them.]

### 2.3 What is not Customer Personal Data

The following is not Customer Personal Data, and we do not process it on your behalf: your jobs, queues, workflow histories and event logs, job arguments, payloads and results, connection strings, keys and tokens that stay in your infrastructure; the contents of your Redis and PostgreSQL instances; and your own end users' personal data inside them (Section 1.1 of the Privacy Policy). The license and usage metadata of the check-in (Section 1.2(c) of the Privacy Policy) and the payment and billing information held by Stripe (Section 1.2(b)) are also our own controller data, not Customer Personal Data. Data that your own server sends to destinations you configure, such as audit events streamed to your SIEM if you configure audit streaming under an Enterprise license, once that feature is available [OWNER: the streaming settings and the event format exist in the code on this date, but no part of the server that sends the events was found; confirm the feature ships before this paragraph is published.], or alert notifications to your webhooks and mail server, does not pass through us and is not Customer Personal Data either (Section 1.3 of the Privacy Policy). If you send us personal data of your own end users in support material, it becomes support material under item 1 of Section 2.2. Please remove secrets and personal data before you send such material (Section 3.6 of the Terms).

### 2.4 California

For Customer Personal Data that is personal information under the CCPA, we process it as your **service provider** and we will: not **sell** or **share** it (Section 5.2 of the Privacy Policy says we do neither); not retain, use or disclose it for any purpose other than the business purposes in this DPA and the Terms, or outside our direct business relationship with you, except as the CCPA permits; not combine it with personal information from other sources, except as the CCPA permits; comply with the CCPA's obligations that apply to us and give the same level of privacy protection that it requires; tell you if we can no longer meet those obligations; and let you take reasonable steps to make sure we use it as the CCPA requires and to stop and remediate unauthorized use.

---

## 3. Details of the Processing

| Item | Description |
|---|---|
| **Subject matter** | Providing the Paid Services to you: the Portal, the licensing service, support, and "Sign in with JoobQ" for your deployments, as far as it involves Customer Personal Data (Section 2.2). |
| **Duration** | While you hold a Portal account or organization with us, plus the time needed to return or delete the data (Section 9). Support materials: as long as the case is open and the support retention period of Section 4.1 of the Privacy Policy. |
| **Nature of the processing** | Collecting, storing, retrieving, using for authentication and for the administration you request, disclosing to Subprocessors as Section 6 says, and deleting. |
| **Purpose** | To provide and secure the Paid Services as the Terms describe and as your administrators instruct, to respond to your support requests, and to carry out your documented instructions. |
| **Data subjects** | Your organization's members (your employees, contractors and other personnel), who may sign in to your organization's deployments with "Sign in with JoobQ" as their membership allows (their role sets what they may do there); individuals named in support materials that you send us. |
| **Categories of personal data** | Identifiers (email address, username, Portal account identifier); role and organization membership; deployment and organization identifiers; sign-in session, authorization-code and access-token records (kept as one-way hashes where Section 1.2(c-bis) of the Privacy Policy says so); the IP address of the server that makes the sign-in requests; audit-trail entries for administrative actions; and whatever personal data you place in support materials. |
| **Special categories of data** | None intended. You must not send special-category data, criminal-offence data or payment-card data in support materials. [PLACEHOLDER: counsel to confirm that no special-category data is processed.] |
| **Frequency** | Continuous while an account or deployment is in use; support materials once per request. |
| **Location** | Primarily the United States (Oregon), the hosting provider's region for the Portal and its database; Section 8 covers transfers. [PLACEHOLDER: the hosting provider's region for backups.] |

---

## 4. Our Obligations as Processor

### 4.1 Instructions

We process Customer Personal Data only on your documented instructions, which are: the Terms, this DPA, your use and configuration of the Paid Services (including what your administrators do in the Portal), and any further written instruction that we accept and that is consistent with the Terms. We will tell you if we believe an instruction breaches Data Protection Law, and we may stop carrying it out until it is clarified. If Data Protection Law requires us to process the data differently, we will tell you before we do, unless the law forbids it.

### 4.2 Confidentiality

We make sure that the people we authorize to process Customer Personal Data are bound by a duty of confidentiality, and that access is limited to people who need it to provide the Paid Services (Section 4.2 of the Privacy Policy states the need-to-know limit). [PLACEHOLDER: owner to confirm that staff and contractors are bound by a written duty of confidentiality, or drop that part of this sentence; the Privacy Policy does not state it.]

### 4.3 Security

We use technical and organizational measures designed to protect Customer Personal Data that are consistent with Section 4.2 of the Privacy Policy, including TLS encryption for data in transit, hashed passwords, field-level **AES-256-GCM** sealing of sensitive stored secrets such as two-factor secrets, access controls and audit logging for staff, limited staff access on a need-to-know basis, and signed, verified license entitlements. No system is perfectly secure, and we cannot guarantee absolute security. [PLACEHOLDER: owner and counsel to decide whether to attach a fuller security annex (for example encryption at rest at the hosting provider, backups, vulnerability management, staff training, incident response); the text above is limited to the measures the Privacy Policy already states, and nothing more should be promised than is in place.]

### 4.4 Data-subject requests

If a data subject asks us to access, correct, delete, export, restrict or object to the processing of Customer Personal Data, we will forward the request to you promptly where we can tell that it concerns you, and will not answer it ourselves except to say that we have passed it on, unless the law requires otherwise or you instruct us to. We will give you reasonable help, taking account of the nature of the processing, to answer such requests. Section 5.1 of the Privacy Policy says how requests are made to us (by email to [{{privacyEmail}}](mailto:{{privacyEmail}})) and that deletion and export are carried out on request, not through a self-service tool; in the Portal a member can change their organization name and two-factor settings and reset their own password. [PLACEHOLDER: how quickly we will forward and help, for example within a set number of business days.]

### 4.5 Impact assessments and consultation

We will give you reasonable help, taking account of the nature of the processing and the information we have, with data-protection impact assessments and prior consultations with a supervisory authority that your use of the Paid Services requires, and with your obligations about the security of processing.

---

## 5. Your Responsibilities

You are responsible for having a lawful basis and giving the notices required by Data Protection Law for the people whose data you ask us to process (your members, including those who sign in to your organization's deployments, and individuals in your support materials); for making sure that your instructions are lawful; for the personal data in your own jobs, workflows and applications, which we do not receive (Section 3.5 of the Terms); for deciding who your administrators are and keeping your members and roles current; and for not sending us special-category data or payment-card data. Your obligations under Section 3 of the Terms for your own infrastructure are not changed by this DPA.

---

## 6. Subprocessors

### 6.1 Authorization

You give us general authorization to engage the Subprocessors in Section 6.2 to process Customer Personal Data, and to engage others on the terms of Section 6.3. Each Subprocessor processes personal data for us under a contract that requires it to protect the data and use it only on our instructions (Section 3 of the Privacy Policy). [PLACEHOLDER: owner to confirm that each Subprocessor's contract imposes data-protection obligations that are in substance the same as those in this DPA, as GDPR Article 28(4) requires, before this is promised.] We remain responsible to you for each Subprocessor's performance of them, subject to Section 6 of the Terms.

### 6.2 Providers and Subprocessors

This table matches the providers listed in Section 3 of the [Privacy Policy](/privacy) and on our [Subprocessor List](/subprocessors), which also gives each provider's location. The last column says whether the provider is involved in the Covered Processing of Section 2.2; only a provider marked "Yes" is a Subprocessor.

| Provider | What they do | Data involved | In the Covered Processing? |
|---|---|---|---|
| **Stripe, Inc.** (and its affiliates) | Payment processing, subscription and invoice management, tax calculation (Stripe Tax), fraud screening | Name, email, billing address, tax ID and payment details (collected and kept by Stripe), subscription data | No. Billing data is our own controller data (Section 2.3). Listed so that the two documents agree. |
| **Render Services, Inc.** | Hosting of the Sites, Portal and license database | All data described in Section 1.2(a) to (e), stored on its infrastructure | Yes. It hosts the Portal and its database, where Customer Personal Data is stored. |
| **[PLACEHOLDER: email provider]** | Delivering transactional email | Email address, message content | [PLACEHOLDER: whether the provider handles any Customer Personal Data, for example the notices we send to your organization's administrators] |
| **[PLACEHOLDER: any other provider added later, such as error monitoring or a support desk]** | [PLACEHOLDER: function] | [PLACEHOLDER: data] | [PLACEHOLDER: whether it is involved] |

### 6.3 Changes to Subprocessors

If we add or replace a Subprocessor that will process Customer Personal Data, we will give you at least [PLACEHOLDER: notice period, for example 30 days] notice before it starts, by email to your organization's administrators and by updating this page and Section 3 of the Privacy Policy. You may object, on reasonable grounds relating to data protection, within [PLACEHOLDER: objection period, for example 14 days] of the notice, by writing to [{{privacyEmail}}](mailto:{{privacyEmail}}). We will then work with you in good faith to find a solution. If we cannot, you may stop using the Paid Services and cancel as Section 4.4 of the Terms provides. [PLACEHOLDER: whether an objecting customer gets a refund of prepaid fees for the unused period; Section 4.4 of the Terms says no refunds, except as the law requires or we choose.]

---

## 7. Security Incidents

We will notify you without undue delay, and in any case within [PLACEHOLDER: number of hours, counted from when we become aware of the Security Incident], after we become aware of a Security Incident, by email to your organization's administrators. The notice will describe, as far as we then know, what happened, the categories and approximate number of data subjects and records, the likely consequences and the measures we have taken or propose to take, and we will add to it as we learn more. We will take reasonable steps to contain and investigate the Security Incident and to help you meet your own duties to notify supervisory authorities and data subjects. This is in line with Section 4.2 of the Privacy Policy. Our notice of a Security Incident is not an admission of fault or liability.

---

## 8. International Transfers

### 8.1 Where data is processed

We and our Subprocessors are located in or may process data in the United States and other countries that may have different data-protection laws from yours (Section 3 of the Privacy Policy).

### 8.2 Transfer mechanisms

Where Customer Personal Data that is subject to the GDPR, the UK GDPR or the Swiss data-protection law is transferred to a country without an adequacy decision, we rely on the following, in this order of use:

- the **EU-US Data Privacy Framework**, where the recipient is certified and the transfer is covered by it [PLACEHOLDER: confirm each provider's current certification, as Section 3 of the Privacy Policy also says];
- the **Standard Contractual Clauses** in the European Commission's Implementing Decision (EU) 2021/914 (the "**SCCs**"), which are incorporated into this DPA by reference. They apply with **Module Two** (controller to processor) where you are a controller and **Module Three** (processor to processor) where you act as a processor for someone else, with us as the data importer; and
- for the United Kingdom, the **International Data Transfer Addendum** to the SCCs issued by the Information Commissioner, which is incorporated by reference.

[PLACEHOLDER: counsel to confirm the module choices and complete the SCC options: the docking clause (Clause 7), the form of authorization for Subprocessors (Clause 9, which should match Section 6.3), the redress option (Clause 11), the governing law (Clause 17, a law of an EU member state) and the courts (Clause 18), the competent supervisory authority, the annexes (parties, description of the transfer taken from Section 3, security measures from Section 4.3 and the Subprocessor list from Section 6.2), the tables and the ending option of the UK Addendum, and whether the Swiss addendum terms are to be included.]

### 8.3 Onward transfers and government requests

Where Customer Personal Data is transferred outside the EEA or the United Kingdom, we rely on appropriate safeguards, as Section 3 of the Privacy Policy says. [PLACEHOLDER: owner to confirm whether each Subprocessor is required to use a transfer mechanism.] [PLACEHOLDER: counsel to decide what to commit to about requests from public authorities for Customer Personal Data (notice to you, challenge, minimum disclosure), as Clause 15 of the SCCs requires where they apply; Section 3 of the Privacy Policy says only that we may disclose information where the law requires it.]

---

## 9. Return and Deletion

When your Portal account or organization is closed, or the Paid Services end, we will, at your choice, delete or return Customer Personal Data to you, and delete existing copies, unless the law requires us to keep it. In practice: short-lived technical records such as sessions, authorization codes and access tokens are deleted when they expire, as Section 4.1 of the Privacy Policy describes; closure and deletion requests are today handled by us after you email [{{privacyEmail}}](mailto:{{privacyEmail}}), because the Portal has no self-service account deletion; and backups are overwritten on their normal cycle. We may keep what Section 4.1 of the Privacy Policy lets us keep as a controller, such as billing and tax records. [PLACEHOLDER: the deadline for completing deletion after closure (for example 30 days), the form of an export, the backup retention period of the hosting provider and the closure procedure; these must match Section 4.1 of the Privacy Policy, which has the same open points.]

---

## 10. Information and Audits

We will give you the information that Data Protection Law requires us to make available to show that we comply with this DPA, which is this page, the Privacy Policy and our answers to your reasonable written questions. [PLACEHOLDER: owner and counsel to decide how audits work: whether we offer third-party audit reports or certifications (none are claimed here), how often and on what notice you may audit or ask for a questionnaire, how it is kept confidential and who bears the cost; supervisory authorities' audit rights stay unaffected.]

---

## 11. Term and General

Subject to Section 12.1, this DPA applies from when you accept the Terms, or from the date a signed copy takes effect (Section 12), for as long as we process Customer Personal Data, and survives until we have deleted or returned it under Section 9. Where a provision of this DPA is unenforceable, the rest stays in effect. We may update this DPA as Section 13 says. Nothing in this DPA gives a data subject a right against us that Data Protection Law does not give.

---

## 12. How to Sign This DPA

### 12.1 Whether it applies without a signature

[PLACEHOLDER: counsel to decide whether this DPA applies automatically as part of the Terms, with the SCCs incorporated by reference, once a Customer accepts the Terms, or only once a signed copy is returned. Sections 1.4 and 11 depend on this decision. If it applies automatically, Sections 1.5 and 10 (entire agreement) of the Terms must list it.]

### 12.2 Getting a signed copy

Some customers' counsel require a signed DPA. Email **[{{privacyEmail}}](mailto:{{privacyEmail}})** with your organization's legal name and address, the name and title of your signatory, and the contact details of your data-protection officer or privacy contact, if you have one, and the Portal organization it concerns. [PLACEHOLDER: the signing mechanism: for example a pre-signed PDF at a stated address that the customer countersigns, or an e-signature request sent by us; who signs for JoobQ; and the time in which we will return it.]

### 12.3 This page is a summary

This page is a summary of the terms. A signed DPA, with the full text of the SCCs and their annexes, is the complete document, and if it differs from this page, the signed document controls between you and us. This page is not legal advice, and counsel confirms the final text.

---

## 13. Changes to This DPA

We may update this DPA. We will post the new version at **joobq.io/dpa** and change the "Last updated" date. For a material change we will notify account holders by email or in the Portal at least **30 days** before it takes effect, in the way Section 9 of the Terms describes, except where the law requires us to act sooner. A change to the list in Section 6.2 follows Section 6.3, not this Section. A signed DPA is changed only in writing.

---

## 14. Contact

- **{{companyName}}**, {{mailingAddress}}
- Privacy and data-protection requests: **[{{privacyEmail}}](mailto:{{privacyEmail}})**
- Legal: **[{{contactEmail}}](mailto:{{contactEmail}})**
- Data Protection Officer: [PLACEHOLDER: name and email, if one is appointed]
- EU representative (GDPR Article 27): [PLACEHOLDER: name and address, if required]
- UK representative (UK GDPR Article 27): [PLACEHOLDER: name and address, if required]
