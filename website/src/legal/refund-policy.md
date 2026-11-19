## About this policy

This Refund Policy explains when **{{companyName}}** ("**JoobQ**", "**we**", "**us**") refunds fees for the Paid Services, how cancellation works, and what a refund or a payment dispute does to your license. It puts in one place what Sections 4.4, 4.6 and 4.7 of our [Terms of Service](/terms) (the "**Terms**") already say, and it is part of the Terms. Words defined in the Terms have the same meaning here. If this page and the Terms conflict, the Terms control.

---

## 1. Plans and how they are billed

| Plan | Billing | How you buy it |
|---|---|---|
| **Pro** | {{priceProMonthly}} per month or {{priceProYearly}} per year, billed in advance through Stripe | Self-serve in the Portal |
| **Pro extra deployments** | {{priceExtraMonthly}} per month or {{priceExtraYearly}} per year each, up to {{extraDeploymentsMax}} ({{deploymentsProTotal}} deployments in all), on the same billing period as the Pro subscription | Added by us on request |
| **Enterprise** | From {{priceEnterpriseYearly}} per year, billed annually in advance | By order form and invoice; see the [order form](/order-form) template |

Taxes are added where they apply (Section 4.3 of the Terms).

## 2. Cancellation

- You can cancel a Pro subscription at any time in the Stripe customer portal linked from your Portal account.
- Cancellation takes effect **at the end of the current paid period**, for monthly and yearly plans alike. You keep access until then and are not charged again.
- A **yearly** subscription that you cancel runs to the end of the paid year and then does not renew. Cancelling does not end it early and does not refund the months left.
- The extra-deployment charge ends with the Pro subscription it belongs to. [OWNER: when the extra deployment slots themselves are removed from an organization whose subscription has ended.]
- An Enterprise subscription ends as its order form says (Section 4.8 of the Terms).

## 3. When we refund

**We do not refund or prorate** partial periods, unused time, unused deployments or downgrades, including the rest of a yearly term after you cancel, except:

1. where the law requires a refund;
2. where we discontinue the Paid Services, in which case we refund prepaid fees for the unused period (Section 8 of the Terms);
3. where we choose to as a goodwill gesture, case by case; and
4. [PLACEHOLDER: optional refund window, for example a full refund of your first payment if you ask within 14 days and have not connected a deployment; for counsel and the owner to decide, together with Section 4.4 of the Terms.]

[COUNSEL: Section 9 of the Terms promises a prorated refund option when we materially reduce the features of a paid tier during a paid period, and Section 8.3 of the [Data Processing Addendum](/dpa) gives a refund of unused prepaid support fees to a customer who bought support separately and objects to a new subprocessor. Decide whether both stay, and list them here if they do.]

[OWNER: who at JoobQ may approve a refund, and how much without a second approval.]

## 4. How to ask for a refund

Email **[{{billingEmail}}](mailto:{{billingEmail}})** from your Portal account's address, with your organization's name and the invoice concerned. We answer within [OWNER: response time, for example five business days]. Approved refunds of payments made through Stripe are paid through Stripe to the original payment method; [OWNER: how a refund of an Enterprise payment made by bank transfer or invoice is paid.] For Stripe refunds, how long they take to arrive depends on your bank or card issuer.

## 5. What a refund or a dispute does to your license

- A **full refund** of your latest payment ends the license at once: your deployments are treated as unlicensed at their next check-in, and Section 4.6 of the Terms applies (the console's management API answers HTTP 402; your workers, queues and the SDK gateway keep running).
- A **partial refund** does not change your license.
- If you **dispute or charge back** a payment, the license ends at once, as for a full refund. Please contact us first so that we can try to resolve the problem (Section 4.7 of the Terms). If the dispute is resolved in our favor, or withdrawn, we restore the license by hand; this is not automatic. [OWNER: confirm this manual reinstatement is the intended practice.]
- A refund never touches your data, which stays in your own infrastructure.

## 6. Failed payments

A failed renewal payment is not a refund. Your access continues for up to **seven (7) days** from the start of the unpaid period while Stripe retries; after that, the license lapses until the invoice is paid (Section 4.7 of the Terms).

## 7. Changes and contact

We may update this policy as Section 9 of the Terms describes. Questions: **[{{billingEmail}}](mailto:{{billingEmail}})**, {{companyName}}, {{mailingAddress}}.
