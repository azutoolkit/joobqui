## About this policy

This Privacy Policy explains how **{{companyName}}**, a {{formationState}} {{entityType}} at {{mailingAddress}} ("**JoobQ**", "**we**", "**us**"), collects, uses, shares and protects personal data when you:

- visit **joobq.io** or its mirror **joobq-website.onrender.com** (the "**Sites**");
- create an account on, or sign in to, the licensing and account portal at **app.joobq.io** (the "**Portal**"); or
- run **JoobQ Pro** or the **JoobQUI** self-hosted console, which contact our license server.

JoobQ is infrastructure software. **You run it in your own network, so the data your applications process stays with you, not with us.** This policy is short on that subject by design and explains the boundary in detail below.

This policy does not cover JoobQ OSS (the open-source library, which has no connection to us and sends us nothing), your own deployments, or other companies' services we link to.

**Our role.** For the account, billing and license data described in this policy, we are the **controller** (GDPR) or **business** (CCPA). The one case in which we act as a **processor** (GDPR) or **service provider** (CCPA) is personal data that a customer chooses to send us in a support request; the [Data Processing Addendum](/dpa) governs that data and nothing else. For the data in your jobs, workflows and applications, **you** are the controller or business and we are not a processor, because we never receive that data.

---

## 1. Information We Collect

### 1.1 What we do NOT collect

**JoobQ never sees, stores, receives or processes the data of your applications.** Specifically, we do not collect, and our software does not transmit to us:

- your **jobs, queues, workflow histories or event logs**;
- **job arguments, payloads or results**, or the personal data of your own end users inside them;
- **database, Redis or other connection strings**, hostnames behind your firewall, or credentials;
- **encryption keys**, session secrets, API tokens or SDK gateway tokens (the only credentials that reach us are ones that we issued: the enrollment token you create in the Portal to connect a server, the deployment's own client identifier and secret, which the server presents on every check-in and every sign-in request, and the access token of a "Sign in with JoobQ" session, as Sections 1.2(c) and 1.2(c-bis) describe); or
- the contents of your **Redis or PostgreSQL** instances.

All of this stays inside the Redis and PostgreSQL instances and network that you operate. Apart from the credentials that we issued (named in the list above), the only exception is information **you choose to send us**, for example by attaching logs, screenshots or a payload sample to a support request. Please remove secrets and personal data before you send such material.

### 1.2 Data sent to us

#### (a) Account and organization information

When you create a Portal account or organization, we collect your **email address**, a **username**, your **organization name**, your **role** in the organization, and a **hash of your password** (we never store your password in readable form). If you enable two-factor authentication, we store the authenticator secret, sealed with encryption, and your recovery codes only as one-way hashes. If you sign in through an identity provider, we receive the identifiers that provider shares (such as your subject identifier and email). We also keep security-related records for your account, such as sign-in sessions, verification and password-reset events, and an audit trail of administrative actions in the Portal. When you connect a self-hosted server, we store the deployment's name or label, its public address, the public half of its installation key and the software version it reports, together with the record of the connection request (including the IP address it came from and who approved it).

#### (b) Payment and billing information

Payments are handled by **Stripe**. You enter your card or other payment details directly into Stripe's pages, and **we do not receive or store your full card number**. Your billing name, address, tax identification number and payment-method details are collected and kept by Stripe, and we do not store them. What we store ourselves is the Stripe customer and subscription identifiers, the subscription state, the plan (tier) and its limits, and the date through which you have paid, which we use to determine whether your license is paid. We also keep the identifiers of the Stripe events we have processed, for a limited time, so that no event is applied twice.

#### (c) The automated license check-in

When you connect a self-hosted server (by device code or enrollment token), it sends our license server the deployment's public address (and, for an enrollment, the enrollment token you created in the Portal, to `/v1/licensing/enroll`), a name or label of up to 100 characters, its software version and the public half of its installation key, which we keep as Section 1.2(a) says. After that, paid deployments contact our license server at `app.joobq.io` over HTTPS at start-up and then **about every 15 minutes**. Each check-in sends only this metadata:

| Data | Purpose |
|---|---|
| **JoobQUI version** | Compatibility, update notices, support |
| **Active user count** (the number of console users) | Checking seat limits of your tier |
| **Worker count** | Checking usage against your tier and Pro entitlement |
| **JoobQ Pro features in use** | Delivering and verifying your Pro entitlement |
| **Instance ID** (a random identifier for the installation, or, if none can be saved, the server's host name and process number) | Telling deployments apart; counting deployments |
| **Deployment origin** (the public address you configured for the deployment, such as `https://console.example.com`) | Binding the license to your deployment |

Each check-in carries the deployment's client identifier and secret, which we issued when it connected, as HTTP Basic credentials, and is signed with an installation key whose public half we hold. Our servers also see the **IP address** from which each check-in arrives, as every server does, and we record it with usage reports. We may also email your organization's administrators about a license or connection event, such as a new connection or a suspected copy of a deployment, and those emails can name the IP address involved. A check-in contains no job, workflow or payload data. We use the response to give your server a signed entitlement and a renewed Pro token.

#### (c-bis) Sign in with JoobQ

A self-hosted server can let its users sign in with their JoobQ Portal account ("**Sign in with JoobQ**"). The same label is also used, on the server's setup page, for connecting the server (Section 1.2(c) and Section 2.6 of the Terms), but the two are separate steps: connecting a server is the device-code or enrollment flow (`/v1/licensing/device/authorize` and `/v1/licensing/device/token`, or `/v1/licensing/enroll`), while signing a person in is the OAuth authorization-code flow with PKCE described here. When a person signs in this way, the server sends the person's browser to the Portal (from its own `/api/v1/saas/start`), the Portal sends it back to the server's `/api/v1/saas/callback` with an authorization code, and the server then contacts `app.joobq.io` over HTTPS, using the deployment's own credentials (its client identifier and secret, as HTTP Basic credentials), and sends us: (i) the **authorization code**, the PKCE **code verifier** that belongs to it and its callback address, to `/oauth/token`, in exchange for an access token; (ii) the **access token** itself, to `/oauth/introspect`, to ask whether it is still valid and for whom, which the server repeats while the person stays signed in (it may keep an answer for a few seconds); and (iii) the access token again, to `/oauth/revoke`, when the person signs out. Our servers also see the **IP address** of the server that makes these requests, as Section 1.2(c) says. The access token is a token that we issued, for a session on our Portal, and it is not an API token, an SDK gateway token or any other secret of your own. We answer with the signed-in person's Portal account identifier, username and role in your organization, your organization and deployment identifiers, the token's scope and the time the session ends. Until the server exchanges it, we keep a record of the authorization code (as a one-way hash) with the PKCE challenge, the account, the Portal browser session it was issued in and its expiry. We keep a record of each access token (as a one-way hash, not the token itself) with the account, organization and deployment it was issued for, its expiry and whether it was revoked, together with the Portal session it belongs to, and our token service keeps the token's claims (such as the account, the deployment, the scope and the expiry) until it expires. We use these records to authenticate the person, to apply the role and the license status of your organization, and to protect accounts and the license server (Section 2). As Section 4.1 says, they are deleted, in batches, once they have expired; a code is also deleted as soon as it is exchanged. The cookies that the server itself sets for this sign-in are listed in Section 5.4.

#### (d) Information from our Sites and Portal

When you use the Sites or Portal, our servers and hosting provider automatically log technical information such as your **IP address, browser and device type, pages requested, referring page and timestamps**. The Portal sets **strictly necessary cookies** to keep you signed in and to complete sign-in steps such as two-factor and single sign-on (they are marked Secure, HttpOnly and SameSite, and last from a few minutes to about an hour). The Portal's web console also keeps preferences, such as your theme, sidebar state, chosen plan and selected filters, in your browser's local storage, and the organization you are working in in its session storage; this stays on your device. The Sites and the documentation set no cookies from our own code and keep only display choices (your theme, your preferred code language and your search settings) in local storage. Section 5.4 lists each item. [PLACEHOLDER: confirm that the Sites still use no advertising cookies, no cross-site tracking and no third-party analytics; if analytics are added, update this section.]

#### (e) Communications

If you email us, use a contact form, or request support, we keep the message, your contact details and our replies.

### 1.3 Data your server sends to destinations you choose

Your self-hosted JoobQUI server can send data from your own infrastructure to destinations that **you** configure, without passing through us. We do not receive, see or store this data, and we are not a processor of it:

- **Audit streaming to your SIEM (Enterprise).** With an Enterprise license, an administrator of your server can set a SIEM address and token on its Settings page. The server then sends the events of its own audit log (for each event: when it happened, the actor and role, the client address recorded with it, the action, its target, any detail, the outcome and the request identifier) as JSON lines over HTTPS to that address. You choose the destination and its provider, so that flow is between you and that provider (a controller-to-controller or controller-to-processor flow of your own), and your agreement with that provider governs it. [COUNSEL: confirm that the provider has no role in this flow, given that we only supply the software.] [OWNER: the streaming settings and the event format exist in the code on this date, but no part of the server that sends the events was found; confirm the feature ships before this paragraph is published.]
- **Alert notifications.** Webhook and email notification channels that your administrators set up send alert messages to the addresses they choose: a webhook message goes straight to the webhook address, and an email goes through your own mail server.

**Erasure does not reach events already sent.** When an account is erased on your server, the server rewrites the audit rows it holds that name the account. It cannot change or delete events that it has already sent to your SIEM or another destination: removing them there is for you and that destination's provider.

---

## 2. How We Use Your Information

We use personal data only for these purposes:

1. **License validation and entitlement.** Verifying that your subscription is paid and your deployment is within your tier's limits, issuing and renewing license and Pro entitlement tokens, and applying the grace period when the license server cannot be reached.
2. **Providing the Portal and processing subscriptions.** Creating and securing your account, taking payment, calculating tax, issuing invoices and receipts, and handling cancellations, refunds and disputes.
3. **Sending service and system alerts.** Transactional messages such as email verification, password resets, invitations, trial notices and license and connection notices to your organization's administrators; receipts and payment notices that Stripe sends on our behalf; and notices of material changes to our terms or this policy. These are not marketing. [PLACEHOLDER: if marketing emails are ever sent, add an opt-in and an unsubscribe link here.]
4. **Security, fraud prevention and abuse detection.** Protecting accounts and the license server, rate limiting, detecting license tampering or sharing, and keeping audit records.
5. **Improving performance and the product.** Using usage and performance metadata per deployment, such as the version in use and how Pro features are used, to decide what to fix and build, and to plan capacity.
6. **Support and communications.** Responding to your requests.
7. **Legal compliance.** Keeping records the law requires (such as tax records), enforcing our terms, and responding to lawful requests.

We **do not sell** personal data, we **do not share** it for cross-context behavioral advertising, and we do not use your data to train advertising profiles.

### Legal bases (EEA, UK and similar laws)

| Purpose | Legal basis |
|---|---|
| Providing the Portal, license checks and subscriptions | Performance of our contract with you or, where you use the Portal as a member of a customer organization, our legitimate interest in performing our contract with that organization |
| Security, fraud prevention, product improvement from usage metadata, support | Our legitimate interests in running and protecting a secure business (balanced against your rights) |
| Tax and accounting records, legal requests | Legal obligation |
| Any optional marketing or non-essential cookies we may add | Your consent, which you can withdraw at any time |

---

## 3. Third-Party Processors and Recipients

We share personal data only as needed with providers that process it for us under contracts that require them to protect it and use it only on our instructions. Our [Subprocessor List](/subprocessors) keeps the same list with each provider's location and role:

| Provider | What they do | Data involved |
|---|---|---|
| **Stripe, Inc.** (and its affiliates) | Payment processing, subscription and invoice management, tax calculation (Stripe Tax), fraud screening | Name, email, billing address, tax ID and payment details (collected and kept by Stripe), subscription data |
| **Render Services, Inc.** | Hosting of the Sites, Portal and license database | All data described in Section 1.2(a) to (e), stored on its infrastructure |
| **IONOS** (IONOS Inc. and its affiliate IONOS SE) | Hosting the mailbox behind our support and contact address | The messages you send us and their attachments |
| **Postmark** | Delivering the Portal's transactional email | Email address, message content |
| **[PLACEHOLDER: any other provider added later, such as error monitoring or a support desk]** | [PLACEHOLDER: function] | [PLACEHOLDER: data] |

We may also disclose information: (a) to professional advisers (lawyers, accountants, insurers) under confidentiality duties; (b) if required by law, subpoena or court order, or to protect rights, safety or property; and (c) in connection with a merger, acquisition, financing or sale of assets, in which case we will tell you and the acquirer must honor this policy or give you notice of changes. We do not sell your data to anyone.

**International transfers.** We and our providers are located in or may process data in the United States and other countries that may have different data-protection laws from yours. Where required, we rely on appropriate safeguards, such as the EU-US Data Privacy Framework (where the recipient is certified), the European Commission's Standard Contractual Clauses and the UK Addendum. [PLACEHOLDER: confirm with the providers' current transfer mechanisms.]

---

## 4. Data Retention and Security

### 4.1 Retention

- **Account and license metadata** is kept for as long as your account is active, and so that we can run your license. License check-in and usage records (which include the IP address and instance identifier) are kept until we delete them, which we do when your account is closed or when you ask us to; the Portal does not delete them on a schedule today.
- **Short-lived technical records**: most sign-in sessions, authorization codes and tokens, including the "Sign in with JoobQ" authorization-code and access-token records of Section 1.2(c-bis), are deleted, in batches, once they have expired, connection requests are removed the next time a server asks to connect once they have been expired for an hour, processed Stripe event identifiers are deleted after 90 days, and rate-limit counters (which can include the client IP address or a hash of it) after about one day.
- **After you close your account**: the Portal has no self-service account deletion today. To close an account or have its data deleted, email the privacy address in Section 7, and we handle the request ourselves.
- **Billing and tax records** held by Stripe are kept as Stripe and the law require, and any billing record we keep ourselves is kept for as long as tax law requires.
- **Support communications** are kept for as long as we need them to resolve your request, and are deleted when you ask us to, unless the law requires us to keep them. Personal data in the material attached to a support request (logs, traces, screenshots, snippets) is deleted or anonymized once we no longer need it for the request, as Section 5 of the [Data Processing Addendum](/dpa) says.
- **Server logs and database backups** are kept by our hosting provider, Render, for the standard retention period of the plan we use, and are then overwritten.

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
- **delete** your data (the "right to be forgotten"), subject to legal exceptions such as tax records, which today we carry out on request;
- **restrict** or **object** to some processing, including processing based on legitimate interests;
- **data portability**, meaning to receive your data in a structured, commonly used, machine-readable format and have it transmitted to another controller (today we prepare the export on request);
- **withdraw consent** where we rely on it, without affecting earlier processing; and
- **lodge a complaint** with your data-protection supervisory authority (in the EEA or UK, the authority of your habitual residence, place of work or the place of an alleged infringement).

In the Portal you can change your organization name and your two-factor settings, and reset your password, yourself; we correct anything else on request. To exercise any right, email **[{{privacyEmail}}](mailto:{{privacyEmail}})**. We will verify your identity, which may mean asking you to sign in or confirm details, and respond within **one month** (GDPR) or **45 days** (CCPA), extendable where the law permits. We will not charge you unless a request is manifestly unfounded or excessive. Where we hold data only as part of an organization account, we may refer you to your organization's administrator.

### 5.2 California residents (CCPA/CPRA)

In the last 12 months we have collected the following categories of personal information: **identifiers** (email, username, IP address, instance ID), **commercial information** (subscription and purchase records), **internet or network activity** (check-in and log data), **billing information held by Stripe**, and **professional information** (organization name, role). We collect it from you, from Stripe and from your deployments' check-ins, for the business purposes in Section 2, and disclose it to the service providers in Section 3. California residents may request to **know** what we collect, use and disclose, to **delete** and to **correct** their data, to **opt out of sale or sharing** (we do not sell or share personal information, including that of anyone under 16, so there is nothing to opt out of), and to limit use of sensitive personal information (we do not use it beyond what is needed to provide the service). We will not discriminate against you for exercising your rights. You may use an **authorized agent** to submit a request, and we may ask for proof of authorization. Email [{{privacyEmail}}](mailto:{{privacyEmail}}) or [PLACEHOLDER: toll-free number, if required].

### 5.3 CalOPPA and Do Not Track

This policy is linked from the footer of every page of the Sites. You can visit the Sites without giving us personal information, and you can review and request changes to your data as described above. We do not track you across other websites, and the Sites do not currently change their behavior in response to browser "Do Not Track" signals because we do not engage in that kind of tracking.

<a id="cookies"></a>

### 5.4 Cookies and browser storage

Every item below is set by our own addresses and is either strictly necessary to sign you in and protect your session, or a display preference kept on your own device. We use no advertising or analytics cookies, no third-party scripts, fonts or widgets, and no cross-site tracking, so we show no cookie banner.

**Cookies the Portal sets** (`app.joobq.io`). All three are Secure, HttpOnly and carry a SameSite setting; they are set only when you sign in or take a sign-in step.

| Name | Purpose | Duration |
|---|---|---|
| `joobqui.control_session` | Keeps you signed in to the Portal | 1 hour; removed when you sign out |
| `joobqui.mfa_challenge` | Holds a pending two-factor challenge during single sign-on | 5 minutes |
| `joobqui.oidc` | Ties a single sign-on attempt to the browser that started it | 5 minutes |

**Browser storage.** These items stay in your browser; your browser does not send them to us by itself, and none holds a password or token.

| Name | Where | Purpose | Duration |
|---|---|---|---|
| `joobqui.theme`, `joobqui.sidebar` (`localStorage`) | Portal console | Your light or dark theme and whether the side navigation is collapsed | Until you clear site data |
| `joobqui.plan` (`localStorage`) | Portal console | The plan you picked on a pricing button, so checkout can preselect it | Until a checkout starts or your licence is active |
| `joobqui.scope.team`, `joobqui.scope.service`, `joobqui.scope.worker` (`localStorage`) | Portal console | The filters you selected | Until you clear site data |
| `joobqui.organization` (`sessionStorage`) | Portal console | The organization you are working in; the console sends it to the Portal as a request header | Until you sign out or close the tab |
| `joobq-theme` (`localStorage`) | Website and legal pages | Your light or dark theme | Until you clear site data |
| `joobq-docs-language`, `vitepress-theme-appearance`, `vitepress:local-search-detailed-list` (`localStorage`) | Documentation | Your preferred code language, theme and search display | Until you clear site data |
| `vitepress:local-search-filter` (`sessionStorage`) | Documentation | The text of your last documentation search, which runs in your browser | Until you close the tab |

**Cookies your own JoobQUI server sets.** When a person uses "Sign in with JoobQ" (Section 1.2(c-bis)), your server, on your own domain, sets `joobqui.saas_state` (5 minutes, the state of the sign-in attempt) and `joobqui.saas` (1 hour, the access token the Portal issued; removed at sign-out). We do not set them and do not receive them from the browser. Any other cookie your server sets is yours to describe to your own users.

**Stripe.** To pay or to manage a subscription, the Portal sends your browser to pages hosted by Stripe. Stripe may set its own cookies there; [Stripe's cookie policy](https://stripe.com/legal/cookies-policy) describes them. The Portal does not embed Stripe's scripts in its own pages.

**Your choices.** You can block or delete cookies and site data in your browser. Without the Portal's cookies you cannot sign in to the Portal; without browser storage you lose only your preferences. The website and the documentation stay readable either way.

If we ever add analytics, advertising or other non-essential items, we will list them here and, where the law requires it, ask for your consent before they are set.

### 5.5 Data of your own users

If you are an end user of one of our customers' applications and your data is in a JoobQ queue, we do not have it. Please contact the company that operates the application.

### 5.6 Children

The Sites, the Portal and our paid products are for businesses and developers and are not directed to children. We do not knowingly collect personal data from anyone under **16** (or the age of digital consent in your country). If you believe a child has given us personal data, contact us and we will delete it.

---

## 6. Changes to This Policy

We may update this policy. We will post the new version at **joobq.io/privacy** and change the "Last updated" date above. For **material changes**, we will also notify account holders by email or in the Portal at least **30 days** before the change takes effect (or earlier where the law requires), and, where the law requires, ask for your consent. Your continued use of the Portal or our paid products after the effective date means you accept the update. Earlier versions are available on request.

---

## 7. Contact Us

Questions, requests or complaints about this policy:

- **{{companyName}}**, {{mailingAddress}}
- Privacy: **[{{privacyEmail}}](mailto:{{privacyEmail}})**
- Data Protection Officer: [PLACEHOLDER: name and email, if one is appointed]
- EU representative (GDPR Article 27): [PLACEHOLDER: name and address, if required]
- UK representative (UK GDPR Article 27): [PLACEHOLDER: name and address, if required]
