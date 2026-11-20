## About this list

This page lists the third-party providers that **{{companyName}}** ("**JoobQ**", "**we**", "**us**") uses to run the Sites, the Portal at **app.joobq.io** and the license server, and that process personal data for us. It is the list that Section 3 of our [Privacy Policy](/privacy) and Section 8 and Annex III of our [Data Processing Addendum](/dpa) refer to. Words defined in our [Terms of Service](/terms) have the same meaning here.

**What is not here.** The data of your jobs, queues, workflows and applications stays in the Redis and PostgreSQL instances and network that you operate. We never receive it, so no provider of ours processes it either (Section 1.1 of the Privacy Policy). Destinations that your own self-hosted server sends data to, such as a SIEM that receives your audit log if you configure audit streaming under an Enterprise license,, your alert webhooks or your own mail server, are chosen and contracted by you, not by us (Section 1.3 of the Privacy Policy).

---

## 1. Providers

| Provider | Purpose | Personal data involved | Location | Subprocessor under the DPA? |
|---|---|---|---|---|
| **Stripe, Inc.** (and its affiliates) | Checkout, subscription and invoice management, the customer portal for cancellation and plan changes, tax calculation (Stripe Tax) | Name, email, billing address, tax ID and payment details (collected and kept by Stripe); the subscription and its state | United States; Stripe also processes data in other countries where it operates, under the transfer mechanism in its own privacy documentation | No. It handles Account Data under the Privacy Policy and receives no Support Data |
| **Render Services, Inc.** | Hosting of the Portal and license server, their PostgreSQL database, and the Sites | Everything in Sections 1.2(a) to (e) of the Privacy Policy that we store, including Portal accounts, organization members and roles, connected deployments, license check-in and usage records with the IP address they came from, and the request logs of the Sites and Portal | United States (Oregon region for the Portal and its database); the Sites are served from Render's content delivery network Render may use infrastructure providers of its own, including for backups and content delivery, that see request data; Render lists them in its own documentation | No. It handles Account Data under the Privacy Policy and receives no Support Data |
| **IONOS** (IONOS Inc. and its affiliate IONOS SE) | Hosting the mailbox behind our support and contact address, where support requests arrive and are stored | The messages you send us and their attachments, which can contain personal data if you include it | United States and Germany | Yes, for Support Data: it is the one Subprocessor in Annex III of the DPA |
| **Postmark** | Sending the Portal's transactional email: email verification, password resets, invitations, and license and connection notices to your organization's administrators | Recipient email address and name, the message content (which can name a deployment and an IP address) | United States | No. It sends Portal email, which is Account Data under the Privacy Policy, and receives no Support Data |

This list is complete for the Portal and license server: their code calls no external service other than Stripe's API and the configured mail server, and the Sites load no third-party scripts, fonts or analytics.

## 2. Providers you use directly

Some providers you deal with directly, under their own terms, not as our subprocessors:

- **GitHub** hosts the JoobQUI container images (`ghcr.io`) and the source of JoobQ OSS. When you pull an image or a shard, GitHub receives your request as its own controller.
- **The package registries** of the SDKs (for example PyPI, npm, RubyGems, crates.io, Maven Central, Packagist and NuGet) serve the SDK packages under their own terms.

## 3. Changes to this list

When we add or replace a provider that processes personal data, we update this page and Section 3 of the Privacy Policy. The DPA covers only personal data in support material; its Sections 8.2 and 8.3 set the 30 days' notice we give before a new Subprocessor for that data starts, and how to object. We do not currently send change notices by email; the "Last updated" date at the top of this page changes when the list does.

Questions: **[{{privacyEmail}}](mailto:{{privacyEmail}})**, {{companyName}}, {{mailingAddress}}.
