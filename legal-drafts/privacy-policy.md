# JoobQ Privacy Policy

**Effective date:** [EFFECTIVE DATE]
**Last updated:** [LAST UPDATED DATE]

> **DRAFT. Not legal advice. Have a licensed attorney review before publishing.** Square-bracketed text marks facts you must supply or confirm.

---

## About this policy

This Privacy Policy explains how **[COMPANY LEGAL NAME]** ("**JoobQ**", "**we**", "**us**"), [REGISTERED ADDRESS], collects, uses, shares and protects personal data when you:

- visit **joobq.io** or its mirror **joobq-website.onrender.com** (the "**Sites**");
- create an account on, or sign in to, the licensing and account portal at **app.joobq.io** (the "**Portal**"); or
- run **JoobQ Pro** or the **JoobQUI** self-hosted console, which contact our license server.

JoobQ is infrastructure software. **You run it in your own network, so the data your applications process stays with you, not with us.** This policy is short on that subject by design and explains the boundary in detail below.

This policy does not cover JoobQ OSS (the open-source library, which has no connection to us and sends us nothing), your own deployments, or other companies' services we link to.

**Our role.** For the account, billing and license data described in this policy, we are the **controller** (GDPR) or **business** (CCPA). For the data in your jobs, workflows and applications, **you** are the controller or business and we are not a processor, because we never receive that data.

---

## 1. Information We Collect

### 1.1 What we do NOT collect

**JoobQ never sees, stores, receives or processes the data of your applications.** Specifically, we do not collect, and our software does not transmit to us:

- your **jobs, queues, workflow histories or event logs**;
- **job arguments, payloads or results**, or the personal data of your own end users inside them;
- **database, Redis or other connection strings**, hostnames behind your firewall, or credentials;
- **encryption keys**, session secrets, API tokens or SDK gateway tokens; or
- the contents of your **Redis or PostgreSQL** instances.

All of this stays inside the Redis and PostgreSQL instances and network that you operate. The only exception is information **you choose to send us**, for example by attaching logs, screenshots or a payload sample to a support request. Please remove secrets and personal data before you send such material.

### 1.2 Data sent to us

#### (a) Account and organization information

When you create a Portal account or organization, we collect your **email address**, a **username**, your **organization name**, your **role** in the organization, and a **hash of your password** (we never store your password in readable form). If you enable two-factor authentication, we store the secret and recovery codes needed for it, sealed with encryption. If you sign in through an identity provider, we receive the identifiers that provider shares (such as your subject identifier and email). We also keep security-related records for your account, such as sign-in sessions, verification and password-reset events, and an audit trail of administrative actions in the Portal.

#### (b) Payment and billing information

Payments are handled by **Stripe**. You enter your card or other payment details directly into Stripe's pages, and **we do not receive or store your full card number**. We receive from Stripe a customer identifier, subscription and invoice identifiers and status, the plan you bought, amounts, dates, the payment outcome (including failed payments, refunds and disputes), your billing name and address and tax identification number where you provide them, and limited payment-method details such as card brand and the last four digits. We keep our own ledger of this information to determine whether your license is paid.

#### (c) The automated license check-in

Paid deployments contact our license server at `app.joobq.io` over HTTPS at start-up and then **about every 15 minutes**. Each check-in sends only this metadata:

| Data | Purpose |
|---|---|
| **JoobQUI version** | Compatibility, update notices, support |
| **Active user count** (the number of console users) | Checking seat limits of your tier |
| **Worker count** | Checking usage against your tier and Pro entitlement |
| **JoobQ Pro features in use** | Delivering and verifying your Pro entitlement |
| **Instance ID** (a random identifier for the installation) | Telling deployments apart; counting deployments |
| **Deployment origin** (the public address you configured for the deployment, such as `https://console.example.com`) | Binding the license to your deployment |

Our servers also see the **IP address** from which each check-in arrives, as every server does, and we record it with usage reports. A check-in contains no job, workflow or payload data. We use the response to give your server a signed entitlement and a renewed Pro token.

#### (d) Information from our Sites and Portal

When you use the Sites or Portal, our servers and hosting provider automatically log technical information such as your **IP address, browser and device type, pages requested, referring page and timestamps**. The Portal sets **strictly necessary cookies** to keep you signed in (they are marked Secure, HttpOnly and SameSite, and expire when you sign out or after a limited time). [CONFIRM: The Sites currently use no advertising cookies, no cross-site tracking and no third-party analytics. If you add analytics, update this section.]

#### (e) Communications

If you email us, use a contact form, or request support, we keep the message, your contact details and our replies.

---

## 2. How We Use Your Information

We use personal data only for these purposes:

1. **License validation and entitlement.** Verifying that your subscription is paid and your deployment is within your tier's limits, issuing and renewing license and Pro entitlement tokens, and applying the grace period when the license server cannot be reached.
2. **Providing the Portal and processing subscriptions.** Creating and securing your account, taking payment, calculating tax, issuing invoices and receipts, and handling cancellations, refunds and disputes.
3. **Sending service and system alerts.** Transactional messages such as email verification, password resets, payment-failure notices, and **license-lapse or renewal warnings**, plus notices of material changes to our terms or this policy. These are not marketing. [If you later send marketing emails, add an opt-in and an unsubscribe link here.]
4. **Security, fraud prevention and abuse detection.** Protecting accounts and the license server, rate limiting, detecting license tampering or sharing, and keeping audit records.
5. **Improving performance and the product.** Using aggregated, non-identifying usage and performance metadata, such as the mix of versions in use and how Pro features are used, to decide what to fix and build, and to plan capacity.
6. **Support and communications.** Responding to your requests.
7. **Legal compliance.** Keeping records the law requires (such as tax records), enforcing our terms, and responding to lawful requests.

We **do not sell** personal data, we **do not share** it for cross-context behavioral advertising, and we do not use your data to train advertising profiles.

### Legal bases (EEA, UK and similar laws)

| Purpose | Legal basis |
|---|---|
| Providing the Portal, license checks and subscriptions | Performance of a contract with you |
| Security, fraud prevention, product improvement from aggregated metadata, support | Our legitimate interests in running and protecting a secure business (balanced against your rights) |
| Tax and accounting records, legal requests | Legal obligation |
| Any optional marketing or non-essential cookies we may add | Your consent, which you can withdraw at any time |

---

## 3. Third-Party Processors and Recipients

We share personal data only as needed with providers that process it for us under contracts that require them to protect it and use it only on our instructions:

| Provider | What they do | Data involved |
|---|---|---|
| **Stripe, Inc.** (and its affiliates) | Payment processing, subscription and invoice management, our automated billing ledger events, tax calculation (Stripe Tax), fraud screening | Name, email, billing address, tax ID, payment details, subscription data |
| **Render Services, Inc.** | Hosting of the Sites, Portal and license database | All data described in Section 1.2(a) to (e), stored on its infrastructure |
| **[EMAIL/SMTP PROVIDER]** | Delivering transactional email | Email address, message content |
| **[OTHER PROVIDERS, E.G. ERROR MONITORING, SUPPORT DESK]** | [Function] | [Data] |

We may also disclose information: (a) to professional advisers (lawyers, accountants, insurers) under confidentiality duties; (b) if required by law, subpoena or court order, or to protect rights, safety or property; and (c) in connection with a merger, acquisition, financing or sale of assets, in which case we will tell you and the acquirer must honor this policy or give you notice of changes. We do not sell your data to anyone.

**International transfers.** We and our providers are located in or may process data in the United States and other countries that may have different data-protection laws from yours. Where required, we rely on appropriate safeguards, such as the EU-US Data Privacy Framework (where the recipient is certified), the European Commission's Standard Contractual Clauses and the UK Addendum. [CONFIRM WITH PROVIDERS' CURRENT TRANSFER MECHANISMS.]

---

## 4. Data Retention and Security

### 4.1 Retention

- **Account and license metadata** is kept for as long as your account is active, and so that we can run your license. License check-in records and usage reports are kept [for the life of the account, or [12] months in detail and aggregated afterwards].
- **After you close your account** we delete or anonymize account data within [30] days, except as below.
- **Billing and tax records** (invoices, payment records) are kept for [seven (7)] years or as the law requires.
- **Security and audit logs** are kept for [365] days.
- **Support communications** are kept for [24] months after the case closes.
- **Backups** are overwritten on their normal cycle, within [35] days.

We may keep data longer where needed to resolve a dispute, enforce an agreement, or comply with the law.

### 4.2 Security

We use technical and organizational measures designed to protect personal data, including TLS encryption for data in transit, hashed passwords, field-level **AES-256-GCM** sealing of sensitive stored secrets such as two-factor secrets, access controls and audit logging for staff, limited staff access on a need-to-know basis, and signed, verified license entitlements. No system is perfectly secure, and we cannot guarantee absolute security. If a breach affecting your personal data occurs, we will notify you and regulators as the law requires.

### 4.3 Your payload encryption stays in your control

JoobQ includes **field-level payload encryption using AES-256-GCM**. When you declare a job field as encrypted, that field is sealed before it is written to your Redis, using keys that **you** create and hold. Those keys never leave your infrastructure and are never sent to us, so **JoobQ staff cannot read your sealed payload data**, and we could not hand it over even if asked. You are responsible for choosing which fields to seal and for backing up and rotating your keys (see our Terms of Service).

---

## 5. Your Rights and Choices

### 5.1 Your rights

Depending on where you live, you may have the right to:

- **access** the personal data we hold about you and get a copy;
- **rectify** inaccurate or incomplete data;
- **delete** your data (the "right to be forgotten"), subject to legal exceptions such as tax records;
- **restrict** or **object** to some processing, including processing based on legitimate interests;
- **data portability**, meaning to receive your data in a structured, commonly used, machine-readable format and have it transmitted to another controller;
- **withdraw consent** where we rely on it, without affecting earlier processing; and
- **lodge a complaint** with your data-protection supervisory authority (in the EEA or UK, the authority of your habitual residence, place of work or the place of an alleged infringement).

You can correct much of your account information yourself in the Portal. To exercise any right, email **[privacy@joobq.io]**. We will verify your identity, which may mean asking you to sign in or confirm details, and respond within **one month** (GDPR) or **45 days** (CCPA), extendable where the law permits. We will not charge you unless a request is manifestly unfounded or excessive. Where we hold data only as part of an organization account, we may refer you to your organization's administrator.

### 5.2 California residents (CCPA/CPRA)

In the last 12 months we have collected the following categories of personal information: **identifiers** (email, username, IP address, instance ID), **commercial information** (subscription and purchase records), **internet or network activity** (check-in and log data), **billing information held by Stripe**, and **professional information** (organization name, role). We collect it from you, from Stripe and from your deployments' check-ins, for the business purposes in Section 2, and disclose it to the service providers in Section 3. California residents may request to **know** what we collect, use and disclose, to **delete** and to **correct** their data, to **opt out of sale or sharing** (we do not sell or share personal information, including that of anyone under 16, so there is nothing to opt out of), and to limit use of sensitive personal information (we do not use it beyond what is needed to provide the service). We will not discriminate against you for exercising your rights. You may use an **authorized agent** to submit a request, and we may ask for proof of authorization. Email [privacy@joobq.io] or [toll-free number if required].

### 5.3 CalOPPA and Do Not Track

This policy is available through a link titled "Privacy" on every page of the Sites. You can visit the Sites without giving us personal information, and you can review and request changes to your data as described above. We do not track you across other websites, and the Sites do not currently change their behavior in response to browser "Do Not Track" signals because we do not engage in that kind of tracking.

### 5.4 Cookies

The Portal uses strictly necessary cookies for authentication and security. You can block cookies in your browser, but then you cannot sign in to the Portal. [If you add analytics or marketing cookies, add a consent banner and describe them here.]

### 5.5 Data of your own users

If you are an end user of one of our customers' applications and your data is in a JoobQ queue, we do not have it. Please contact the company that operates the application.

### 5.6 Children

The Sites and Paid Services are for businesses and developers and are not directed to children. We do not knowingly collect personal data from anyone under **16** (or the age of digital consent in your country). If you believe a child has given us personal data, contact us and we will delete it.

---

## 6. Changes to This Policy

We may update this policy. We will post the new version at **joobq.io/privacy** and change the "Last updated" date above. For **material changes**, we will also notify account holders by email or in the Portal at least **30 days** before the change takes effect (or earlier where the law requires), and, where the law requires, ask for your consent. Your continued use of the Paid Services after the effective date means you accept the update. Earlier versions are available on request.

---

## 7. Contact Us

Questions, requests or complaints about this policy:

**[COMPANY LEGAL NAME]**
[REGISTERED ADDRESS]
Privacy: **[privacy@joobq.io]**
[Data Protection Officer, if appointed: [NAME / EMAIL]]
[EU representative under GDPR Article 27, if required: [NAME / ADDRESS]]
[UK representative under UK GDPR Article 27, if required: [NAME / ADDRESS]]
