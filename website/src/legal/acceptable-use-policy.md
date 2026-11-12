## 1. Introduction and Scope

### 1.1 Who we are and what this policy is

This Acceptable Use Policy (the "**Policy**") is issued by **{{companyName}}**, a {{formationState}} {{entityType}} with its mailing address at {{mailingAddress}} ("**JoobQ**", "**we**", "**us**", "**our**"). It tells you ("**you**", "**your**", "**Customer**") what you may not do with our websites, our Portal and the Paid Services, and how to report abuse and security problems.

This Policy is incorporated into, and supports, our [Terms of Service](/terms) (the "**Terms**"; Sections 1.5, 3.7, 8 and 10 of the Terms refer to it). Words defined in the Terms, such as "**Sites**", "**Portal**", "**Paid Services**", "**Self-Hosted Software**", "**Proprietary Materials**", "**Customer Content**" and "**deployment**", have the same meaning here. The [License Agreement](/license) and the [Privacy Policy](/privacy) apply together with it.

### 1.2 What it covers

This Policy applies to your use of:

- the **Sites**, including the documentation published there;
- the **Portal** at {{portalUrl}} and the license server behind it, including the device-code, enrollment-token and check-in requests that your deployments make to it (Sections 2.4 and 2.6 of the Terms); and
- **JoobQ Pro**, **JoobQUI** and the SDK gateway that is part of JoobQUI, which together are Paid Services, in so far as they are used with our systems or in breach of their license.

### 1.3 What it does not cover

JoobQUI, JoobQ Pro and the SDK gateway run on infrastructure you control, and we have no access to it (Sections 3.1 and 3.6 of the Terms). **This Policy does not regulate the business content of your own jobs, workflows, payloads and applications, or what your own workers do, which is Customer Content and your responsibility under Sections 3.2, 3.5 and 6.2 of the Terms.** It applies to that content only where our infrastructure is used to host, send, store or relay it, for example in a support request you send us, a deployment name or organization name you store in the Portal, or an email our systems send for you.

It also does not restrict anything the MIT License gives you in **JoobQ OSS** or in the SDKs that carry an open-source license (Section 2.2 of the Terms). Nothing here is a license term for them.

### 1.4 How it fits with the Terms

Section 3.7 of the Terms already bars you from using the Paid Services to violate law or others' rights, to attack, probe or overload systems you do not own or have permission to test, to introduce malware, to bypass licensing or usage limits, and to build a competing product by copying our proprietary code or images. Sections 2.4 and 5.4 of the Terms, and Sections 4.1 and 4.2 of the License Agreement, restrict tampering with license checks and the use of the Proprietary Materials. **This Policy does not replace or narrow them.** It spells out, for our own services, what those rules mean in practice. Where this Policy and the Terms differ, the Terms control (and a signed order form controls over both, Section 1.5 of the Terms).

---

## 2. Prohibited Conduct

You must not do any of the following yourself, and must not help, instruct or allow anyone else to do them.

### 2.1 Abusing the license server and the Portal

- Sending requests to the license server or the Portal in a way that is not part of normal use of the Paid Services, including repeatedly requesting device codes, enrollment tokens or check-ins at a rate that harms the service, or replaying captured requests.
- Evading, resetting or working around a **rate limit**, a lock-out, an attempt limit or any other throttle we apply, for example by spreading requests across many addresses or accounts.
- Guessing or brute-forcing passwords, one-time codes, recovery codes, user codes, enrollment tokens, join tokens, API tokens, session values or any other credential, or using credentials obtained from another service ("credential stuffing").
- Registering accounts, organizations or deployments in bulk or by automated means, or to get around the limits of a tier, or giving false information when you register (Sections 2.1 and 2.6 of the Terms).

### 2.2 Sharing credentials, accounts and licenses

- Sharing a Portal account, a password, a second-factor secret or recovery codes with another person, or letting more people use one named account than that account is for (Section 2.1 of the Terms makes you responsible for everything done under your account).
- Handing an API token, an enrollment token, a join token, an SDK gateway token or a **deployment credential** to a person or an organization that you are not responsible for, or sharing a deployment's credentials between unrelated organizations (Section 2.6 of the Terms).
- Using a license, an entitlement or a JoobQ Pro key that was issued to another organization or deployment, or letting another organization use yours, or reselling or sublicensing your license (Sections 5.3 and 5.4 of the Terms; Sections 4.1 and 4.2 of the License Agreement).

### 2.3 Circumventing the license check

- Blocking, spoofing, replaying or altering a check-in, forging or editing an entitlement or a license, or running a deployment that has been copied from another so that it appears to be a different deployment, and using a development or test build with licensing switched off or its trusted keys replaced in production (Sections 2.4 and 5.4 of the Terms; Section 4.2 of the License Agreement, which sets these out). [PLACEHOLDER: counsel to confirm, as for the corresponding bullets of Section 4.2 of the License Agreement, which go beyond Section 5.4 of the Terms: forged or reused licenses, copied deployments, and development builds in production.]
- Using the Paid Services on more deployments than your tier allows (Section 2.3 of the Terms).

### 2.4 Scanning, probing and attacks

- **Scanning, probing, testing or attempting to breach** the Portal, the license server, the Sites or our hosting without our prior written permission, except for testing your own deployment as Section 4 describes. This includes vulnerability scans, port scans, fuzzing and load tests.
- Launching or taking part in denial-of-service or overload attacks, or any action that disrupts or degrades our services or the hosting provider's network.
- Attempting to **access data, accounts, tokens, deployments or licenses that are not yours**, including those of another customer or organization, or to gain a higher role than you were given.
- Introducing viruses, malware, ransomware, backdoors or any other harmful code into our systems, our downloads, our images or other customers' systems, or distributing it with our services.

### 2.5 Misusing email and messaging

The Portal sends email for you: email-address confirmations, password resets, and license and connection notices to administrators. You must not use these features, or any contact or support channel of ours, to:

- send unsolicited or bulk email ("spam"), or phishing, or to flood anyone's mailbox, for example by repeatedly submitting someone else's email address to sign-up, confirmation or password-reset forms;
- send messages that mislead the recipient about who sent them; or
- harass, threaten or defraud anyone.

### 2.6 Scraping and automated access

Using robots, spiders, scrapers or other automated means to collect content or data from the Portal, or to collect content from the Sites in bulk, other than ordinary indexing by search engines that follow our `robots.txt`, or doing so in a way that burdens the Sites. Reading our public documentation by automated tools for your own use at a reasonable rate is not treated as scraping by this Policy. We do not give permission to extract data from the Portal other than through the features it offers.

### 2.7 Unlawful, infringing or harmful content in what is stored with us

Storing, sending or publishing through our services anything that is unlawful, that infringes another person's rights, or that is defamatory, harassing, hateful, deceptive or otherwise harmful. This applies to everything you put in our systems, such as organization names, usernames, deployment names and labels, support messages, and anything you attach to them. Because we do not receive Customer Content (Section 5.5 of the Terms), we expect this to concern only the material in this paragraph. Do not send us secrets or personal data in a support request (Section 3.6 of the Terms).

### 2.8 Impersonation and false claims

Pretending to be another person, another customer or JoobQ; using our name, logo or marks to suggest an affiliation, endorsement or authority that you do not have, or building a look-alike site, mailing or sign-in page (Section 5.4 of the Terms gives the trademark rule); or giving us false information about who you are or what you are entitled to.

### 2.9 Interfering with other customers

Using our services in a way that affects the security, privacy, availability or use of the services by other customers, including consuming a disproportionate share of shared capacity, or interfering with another customer's account, deployments, licenses or data.

### 2.10 Breaking the law

Using the Sites, the Portal or the Paid Services in violation of applicable law, including export-control and sanctions law (Section 10 of the Terms), or to commit or facilitate a crime.

---

## 3. Reporting Abuse

If you see conduct that breaks this Policy, such as spam that appears to come from our systems, use of our name for fraud, or someone else misusing a JoobQ-branded service, report it to **[{{abuseEmail}}](mailto:{{abuseEmail}})**. Please include what you saw, when, any message headers or links, and how we can reach you. We will try to treat the report in confidence, as far as the law allows, but we may need to give the person you report enough information to answer it.

Reports of intellectual-property infringement go to [{{dmcaEmail}}](mailto:{{dmcaEmail}}); see our [DMCA Policy](/dmca) for what a notice must contain. For problems with your own account, write to [{{supportEmail}}](mailto:{{supportEmail}}) or use the support channel on our pricing page or in your order form (Section 10 of the Terms).

---

## 4. Reporting Security Vulnerabilities

If you find a security vulnerability in the Portal, the license server, the Sites, JoobQUI, JoobQ Pro or the SDKs, please report it to **[{{securityEmail}}](mailto:{{securityEmail}})**, the same address that Sections 2.1 and 10 of the Terms give. Please:

- give us a description, the affected address or product and version, the steps to reproduce, and what you think the impact is;
- allow us reasonable time to investigate and fix the problem before you tell anyone else, as Section 10 of the Terms asks;
- make a good-faith effort to avoid harm: do not access, change, copy or delete data that is not yours, do not degrade the service, do not use social engineering against our staff or customers, and stop and tell us as soon as you reach other people's data; and
- send us no more personal data or secrets than are needed to show the problem.

[PLACEHOLDER: owner and counsel to decide whether to commit to an acknowledgement and fix time, to publish a safe-harbor statement for good-faith research that follows this Section, whether to offer a bug bounty or credit, and whether to publish an encryption key or a security.txt file.] Testing your **own** JoobQUI deployment, on infrastructure you control and subject to the License Agreement, is not prohibited by Section 2.4: it is yours to test. Findings in the software itself are still welcome at the address above.

---

## 5. Enforcement

### 5.1 What we may do

If we reasonably believe that you or someone using your account has broken this Policy, we may, in proportion to the seriousness of the problem, and with notice where practicable but without a cure period (Section 8 of the Terms):

1. **warn** you and ask you to stop and put it right;
2. **limit** the conduct, for example by rate-limiting or blocking requests or addresses, removing content from our systems, or refusing a request;
3. **suspend** your account, a token or credential, or the license of a deployment; and
4. **terminate** your account and license under Section 8 of the Terms, and report the conduct to the authorities where we think the law requires or justifies it.

Which step we take depends on the harm, how often and how deliberately it was done, whether it can be put right, and whether the law or the security of our systems or other customers requires quick action. We do not have to follow the steps in order.

### 5.2 How this relates to the Terms

Suspension and termination work as Section 8 of the Terms provides. A breach of this Policy is a breach of Section 3.7 of the Terms, so, as Section 8 of the Terms says, we may suspend or terminate for it **at once**, without the ten-day cure period that applies to other material breaches, and we may take the narrower steps in Section 5.1 (rate limiting, blocking, or suspending a credential or a deployment's license) without one either. When a license is suspended or ends, a deployment is treated as in Section 4.6 of the Terms and Section 5.6 of the License Agreement: the console is locked, but, as those Sections say, we do not delete, lock or access your data, and your own applications are not stopped by us. The effects of termination in Section 8 of the Terms apply. A suspension or termination under this Policy does not entitle you to a refund or credit, except as Section 4.4 and Section 8 of the Terms provide or the law requires.

### 5.3 What we may look at

To find and stop abuse we use the information that our services receive anyway: request logs, rate-limit counters, the check-in data described in Section 1.2(c) of the [Privacy Policy](/privacy), and the records of the Portal's audit log. Section 2 of the Privacy Policy lists security, fraud prevention and abuse detection as a purpose. We do not access your deployment, your Redis or your PostgreSQL to enforce this Policy (Section 3.6 of the Terms), and we are not required to monitor anything.

### 5.4 Cooperation with authorities

We may preserve and disclose information where the law requires it or where it is needed to protect rights, safety or property, as Section 3 of the [Privacy Policy](/privacy) says.

---

## 6. No Change to Liability or Rights

This Policy does not give you any right, and it does not make us responsible for the conduct of anyone else. We have no duty to enforce it, and a failure to act on one occasion does not waive it. **It does not expand or limit our liability, and it does not change the disclaimers, the exclusion of damages, the cap or the exceptions in Sections 6.1 to 6.5 of the Terms, or the indemnities in Section 6.6**, which, as Section 6.6(c) says, includes your breach of Section 3.7 of the Terms. The Terms' governing law and dispute provisions (Section 7) apply to any dispute about this Policy.

---

## 7. Changes to This Policy

We may update this Policy. We will post the new version at **joobq.io/acceptable-use** and change the "Last updated" date. For a material change we will notify account holders by email or in the Portal at least **30 days** before it takes effect, in the way Section 9 of the Terms describes, except where we must act sooner for legal or security reasons. Continued use after the effective date is acceptance, and if you do not agree you may cancel before then (Section 4.4 of the Terms).

---

## 8. Contact

- **{{companyName}}**, {{mailingAddress}}
- Abuse reports: **[{{abuseEmail}}](mailto:{{abuseEmail}})**
- Security vulnerabilities: **[{{securityEmail}}](mailto:{{securityEmail}})**
- Legal: **[{{contactEmail}}](mailto:{{contactEmail}})**
