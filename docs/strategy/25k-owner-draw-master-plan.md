# $25,000/month owner draw: master plan

Planning document for JoobQ, LLC (New Jersey, formation pending). Every number here comes from
`tools/breakeven-simulator/` (open `index.html` in a browser; no build, no network). Change an assumption there,
export the scenario, and paste the result here when the plan changes.

**Status of the inputs.** The list price is <!--price:pro.monthly-->$149<!--/price--> a month (decided 2026-11-17). The
unit-economics tables below still show the 249 scenario the target was first set against and are being rebased; the
table in "Price scenarios" shows what each price needs. Taxes are an estimate, not tax advice.

## Unit economics (baseline scenario)

| Item | Value | How |
|---|---|---|
| Monthly plan | $249.00 | |
| Annual plan | $2,490.00 ($207.50/month) | 10 x monthly |
| Mix | 40% annual, 60% monthly | assumption |
| Blended revenue per customer | $232.40/month | 0.6 x 249 + 0.4 x 207.50 |
| Payment fee | $11.94/month | 5% + $0.50 per charge: 0.6 x 12.95 + 0.4 x 125.00 / 12 |
| Marginal hosting cost | $0.00 | customers host everything |
| Net contribution per customer | $220.46/month (94.86%) | |
| Fixed costs | $125.00/month | demo cluster, licence service, mail and DNS, registered agent |
| Break-even | 1 customer | $232.40 covers $125.00 |
| $25,000/month before tax | 114 customers | $26,493.60 MRR, $25,007.82 owner draw |
| Cash on day 1 per 10 sign-ups | $10,876.30 | 4 annual x $2,365.00 + 6 monthly x $236.05 |
| One-time setup | $125 NJ filing | recovered by the first sale |

The 5% + $0.50 fee is what a merchant of record charges. Billing stays on Stripe, which costs less (2.9% + $0.30 gives
$225.47 net per customer and 112 customers), but Stripe does not file sales tax or VAT for you. Keep the higher fee in
the plan as the budget for tax compliance.

## What $25,000 means: before and after tax

| Target | Customers | MRR | Notes |
|---|---|---|---|
| Break-even | 1 | $232.40 | |
| $25,000/month LLC profit before tax (Mode A) | 114 | $26,493.60 | |
| $25,000/month personal cash after tax, LLC (Mode B) | 190 | $44,156.00 | self-employment tax on all profit |
| $25,000/month personal cash after tax, S-corp, 40% salary (Mode B) | 184 | $42,761.60 | payroll tax on the salary only |

Mode B uses 2025 federal and New Jersey rates for a single filer and leaves out the QBI deduction, itemizing, the NJ
BAIT election and retirement or health deductions, so real tax is probably lower. The S-corp salary share must be a
reasonable salary for the work; 40% is an assumption to discuss with an accountant, not a recommendation. The S-corp
election costs payroll software and a second tax return, which the model does not price.

## Price scenarios

Same assumptions, different list price (annual = 10 x monthly):

| Monthly price (USD) | Net per customer | Customers for Mode A | Customers for Mode B (S-corp 40%) | Months to Mode A at 4.8 sign-ups/month |
|---|---|---|---|---|
| 79 (old price) | $69.73 | 361 | 581 | not within 10 years (churn caps the base at 320) |
| 149 (list price) | $131.80 | 191 | 307 | 60 |
| 199 | $176.13 | 143 | 230 | 40 |
| 249 | $220.46 | 114 | 184 | 30 |

The old price of 79 could not reach the target with this funnel. A higher price only helps if conversion holds: against
79, a price of 149 needs 53% of the buyers, 199 needs 40% and 249 needs 32% to earn the same revenue. The competitor price survey
(2026-11-16, from search summaries, not yet confirmed on vendor pages) put the closest self-hosted products at $99 to
$139 a month and the "enterprise entry" tier at $269 to $299.

## Funnel

Sign-ups per month = visitors x visitor-to-open-source rate x open-source-to-Pro rate. The defaults (4,000 x 4% x 3%)
give 4.8 paying sign-ups a month. With 1.5% monthly churn:

| Technical visitors / month | Sign-ups / month | Months to 114 customers |
|---|---|---|
| 4,000 | 4.8 | 30 |
| 8,000 | 9.6 | 13 |
| 12,000 | 14.4 | 9 |

None of these rates is measured yet. The first job after launch is to replace them with real numbers: visitors from
the site analytics, installs from registry downloads, sign-ups from the billing ledger. Churn at 1.5% a month caps the
customer base at sign-ups / churn (320 at the defaults); at 5% the cap is 96 and the target is out of reach.

Annual plans are paid up front, so cash runs ahead of recurring revenue in the first year. Do not spend it as income:
the simulator's reserve slider holds a share back.

## Calendar

1. **Before the LLC paperwork clears.** No payments. Waitlist with a 14-day trial key, decide the price, confirm the
   competitor prices on the vendors' own pages, have the legal pages reviewed (`website/LEGAL_REVIEW.md`).
2. **Launch and benchmarks.** Turn checkout on. Publish the reproducible benchmark suite with measured numbers only.
   Goal: first 10 customers, real funnel rates.
3. **Search and the polyglot wedge.** Migration guides (Oban, Sidekiq, BullMQ, Celery), the Elixir SDK, `llms.txt`,
   the error-code reference. Goal: the visitor count in the funnel table.
4. **Annual cash.** Default the toggle to annual, offer the annual plan at renewal time, raise the price for new
   customers once there are public references. Goal: 114 customers, then the after-tax count.

## Six hours a week

| When | Time | Work |
|---|---|---|
| Tuesday | 2 h | One permanent technical asset: a guide, a benchmark, an SDK improvement |
| Thursday | 3 h | Remove one point of friction between landing page and first paid job |
| Saturday | 1 h | Pro support queue, asynchronous |

Support load in the model is customers x 0.15 tickets a month x 10 minutes: 0.66 hours a week at 114 customers, 0.87
at 150, 1.10 at 190. Both rates are assumptions. Track real tickets per customer from the first month; if it passes
0.2, spend the Thursday block on the top ticket cause until it drops.

## Launch-day switches

To be filled in when the checkout milestone lands. Today billing is controlled by the Stripe price variables listed in
`CLAUDE.md` (`JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`, `JOOBQUI_STRIPE_PRO_YEARLY_PRICE`, `JOOBQUI_STRIPE_LIVE_MODE`).
