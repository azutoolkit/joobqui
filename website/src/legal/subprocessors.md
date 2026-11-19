## About this list

This page lists the third-party providers that **{{companyName}}** ("**JoobQ**", "**we**", "**us**") uses to run the Sites, the Portal at **app.joobq.io** and the license server, and that process personal data for us. It is the list that Section 3 of our [Privacy Policy](/privacy) and Section 6.2 of our [Data Processing Addendum](/dpa) refer to. Words defined in our [Terms of Service](/terms) have the same meaning here.

**What is not here.** The data of your jobs, queues, workflows and applications stays in the Redis and PostgreSQL instances and network that you operate. We never receive it, so no provider of ours processes it either (Section 1.1 of the Privacy Policy). Destinations that your own self-hosted server sends data to, such as a SIEM that receives your audit log if you configure audit streaming under an Enterprise license, once that feature is available [OWNER: the streaming settings and the event format exist in the code on this date, but no part of the server that sends the events was found; confirm the feature ships before this paragraph is published.], your alert webhooks or your own mail server, are chosen and contracted by you, not by us (Section 1.3 of the Privacy Policy).

---

## 1. Providers

| Provider | Purpose | Personal data involved | Location | Subprocessor under the DPA? |
|---|---|---|---|---|
| **Stripe, Inc.** (and its affiliates) | Checkout, subscription and invoice management, the customer portal for cancellation and plan changes, tax calculation (Stripe Tax) | Name, email, billing address, tax ID and payment details (collected and kept by Stripe); the subscription and its state | United States [OWNER: confirm Stripe's processing locations and transfer mechanism] | No. It handles Account Data under the Privacy Policy and receives no Support Data |
| **Render Services, Inc.** | Hosting of the Portal and license server, their PostgreSQL database, and the Sites | Everything in Sections 1.2(a) to (e) of the Privacy Policy that we store, including Portal accounts, organization members and roles, connected deployments, license check-in and usage records with the IP address they came from, and the request logs of the Sites and Portal | United States (Oregon region for the Portal and its database); the Sites are served from Render's content delivery network [OWNER: Render's backup location, and whether Render uses a content delivery or edge provider of its own, such as Cloudflare, that sees request data] | No. It handles Account Data under the Privacy Policy and receives no Support Data |
| **IONOS** (IONOS Inc. and its affiliate IONOS SE) | Hosting the mailbox behind our support and contact address, where support requests arrive and are stored | The messages you send us and their attachments, which can contain personal data if you include it | United States and Germany | Yes, for Support Data: it is the one Subprocessor in Annex III of the DPA |
| **[OWNER: email provider, for example the SMTP service whose credentials the Portal uses]** | Sending the Portal's transactional email: email verification, password resets, invitations, and license and connection notices to your organization's administrators | Recipient email address and name, the message content (which can name a deployment and an IP address) | [OWNER: location] | [OWNER: yes if it carries notices about your organization's members or deployments] |
| **[OWNER: any other provider in use, such as a support desk, error monitoring or log storage]** | [OWNER: purpose] | [OWNER: data] | [OWNER: location] | [OWNER: yes or no] |

[OWNER: confirm that no other provider processes Portal data. The code of the Portal and license server calls no external service other than Stripe's API and the configured mail server, and the Sites load no third-party scripts, fonts or analytics; services used outside this code (a support desk, a CRM, a shared mailbox) are not visible in it.]

[OWNER: the repository also contains a Fly.io configuration (`fly.toml`, an app named `joobqui` with an Upstash Redis host). If JoobQ itself runs that app with real users, for example as a demo, Fly.io and Upstash process personal data for us and belong in this list; if it is unused, it should be removed from the repository or marked as an example.]

## 2. Providers you use directly

Some providers you deal with directly, under their own terms, not as our subprocessors:

- **GitHub** hosts the JoobQUI container images (`ghcr.io`) and the source of JoobQ OSS. When you pull an image or a shard, GitHub receives your request as its own controller. [COUNSEL: confirm that GitHub is not our processor for these downloads.]
- **The package registries** of the SDKs (for example PyPI, npm, RubyGems, crates.io, Maven Central, Packagist and NuGet) serve the SDK packages under their own terms. [OWNER: confirm which registries the SDKs are published to.]

## 3. Changes to this list

When we add or replace a provider that processes personal data, we update this page and Section 3 of the Privacy Policy. The DPA covers only personal data in support material; its Sections 8.2 and 8.3 set the 30 days' notice we give before a new Subprocessor for that data starts, and how to object. [OWNER: whether customers can subscribe to change notices, for example by email to their organization's administrators.]

Questions: **[{{privacyEmail}}](mailto:{{privacyEmail}})**, {{companyName}}, {{mailingAddress}}.
