# $25,000/month owner draw: master plan

Planning document for JoobQ, LLC (New Jersey, formation pending). Every number here comes from
`tools/breakeven-simulator/` (open `index.html` in a browser; no build, no network). Change an assumption there,
export the scenario, and paste the result here when the plan changes.

**Status of the inputs.** The list price is <!--price:pro.monthly-->$149<!--/price--> a month or <!--price:pro.yearly-->$1,490<!--/price--> a year (decided 2026-11-17) for one production
application. Funnel rates, churn and support load are assumptions until launch produces real numbers. Taxes are an
estimate, not tax advice.

## Unit economics at the list price

| Item | Value | How |
|---|---|---|
| Monthly plan | <!--price:pro.monthly-->$149<!--/price--> | |
| Annual plan | <!--price:pro.yearly-->$1,490<!--/price--> ($124.17/month) | 10 x monthly |
| Mix | 40% annual, 60% monthly | assumption |
| Blended revenue per customer | $139.07/month | 60% monthly + 40% of annual / 12 |
| Payment fee | $7.27/month | 5% + $0.50 per charge, blended over the mix |
| Marginal hosting cost | $0.00 | customers host everything |
| Net contribution per customer | $131.80/month (94.77%) | |
| Fixed costs | $125.00/month | demo cluster, licence service, mail and DNS, registered agent |
| Break-even | 1 customer | $139.07 covers $125.00 |
| $25,000/month before tax | 191 customers | $26,561.73 MRR, $25,048.16 owner draw |
| Cash on day 1 per 10 sign-ups | $6,506.30 | 4 annual prepayments + 6 first months, net of fees |
| One-time setup | $125 NJ filing | recovered by the first sale |

The 5% + $0.50 fee is what a merchant of record charges. Billing stays on Stripe, which costs less (2.9% + $0.30 gives
$134.84 net per customer and 187 customers), but Stripe does not file sales tax or VAT for you. Keep the higher fee in
the plan as the budget for tax compliance.

## What $25,000 means: before and after tax

| Target | Customers | MRR | Notes |
|---|---|---|---|
| Break-even | 1 | $139.07 | |
| $25,000/month LLC profit before tax (Mode A) | 191 | $26,561.73 | |
| $25,000/month personal cash after tax, LLC (Mode B) | 318 | $44,223.20 | self-employment tax on all profit |
| $25,000/month personal cash after tax, S-corp, 40% salary (Mode B) | 307 | $42,693.47 | payroll tax on the salary only |

Mode B uses 2025 federal and New Jersey rates for a single filer and leaves out the QBI deduction, itemizing, the NJ
BAIT election and retirement or health deductions, so real tax is probably lower. The S-corp salary share must be a
reasonable salary for the work; 40% is an assumption to discuss with an accountant, not a recommendation. The S-corp
election costs payroll software and a second tax return, which the model does not price.

## Price scenarios

Same assumptions, different price (annual = 10 x monthly). The 249 row is the plan the target was first set against;
its figures stay pinned in the simulator's tests.

| Monthly price (USD) | Net per customer | Customers for Mode A | Customers for Mode B (S-corp 40%) | Months to Mode A at 4.8 sign-ups/month |
|---|---|---|---|---|
| 79 (old price) | $69.73 | 361 | 581 | not within 10 years (churn caps the base at 320) |
| 149 (list price) | $131.80 | 191 | 307 | 60 |
| 199 | $176.13 | 143 | 230 | 40 |
| 249 | $220.46 | 114 | 184 | 30 |

The price was set for adoption and a simple self-serve sale, not for the shortest path to the target: at this price
the default funnel takes five years. The two levers are the funnel (next section) and a price rise for new customers
once there are public production references. Extra production applications (half price each) and Enterprise (from
<!--price:enterprise.yearly-->$9,000<!--/price--> a year, by invoice) add revenue the model does not count.

## Funnel

Sign-ups per month = visitors x visitor-to-open-source rate x open-source-to-Pro rate. The defaults (4,000 x 4% x 3%)
give 4.8 paying sign-ups a month. With 1.5% monthly churn:

| Technical visitors / month | Sign-ups / month | Months to 191 customers |
|---|---|---|
| 4,000 | 4.8 | 60 |
| 8,000 | 9.6 | 24 |
| 12,000 | 14.4 | 15 |
| 16,000 | 19.2 | 11 |

Reaching the target in 24 months needs about 9.4 paying sign-ups a month: double the default funnel. None of these
rates is measured yet. The first job after launch is to replace them with real numbers: visitors from the site
analytics, installs from registry downloads, sign-ups from the billing ledger. Churn at 1.5% a month caps the customer
base at sign-ups / churn (320 at the defaults); at 5% the cap is 96 and the target is out of reach.

Annual plans are paid up front, so cash runs ahead of recurring revenue in the first year (about $198,000 cumulative
after 24 months at the defaults, against $13,538 of MRR). Do not spend it as income: the simulator's reserve slider
holds a share back.

## Calendar

1. **Before the LLC paperwork clears.** No payments. Waitlist with a 14-day trial key, decide the price, confirm the
   competitor prices on the vendors' own pages, have the legal pages reviewed (`website/LEGAL_REVIEW.md`).
2. **Launch and benchmarks.** Turn checkout on. Publish the reproducible benchmark suite with measured numbers only.
   Goal: first 10 customers, real funnel rates.
3. **Search and the polyglot wedge.** Migration guides (Oban, Sidekiq, BullMQ, Celery), the Elixir SDK, `llms.txt`,
   the error-code reference. Goal: the visitor count in the funnel table.
4. **Annual cash.** Default the toggle to annual, offer the annual plan at renewal time, raise the price for new
   customers once there are public references. Goal: 191 customers, then the after-tax count.

## Six hours a week

| When | Time | Work |
|---|---|---|
| Tuesday | 2 h | One permanent technical asset: a guide, a benchmark, an SDK improvement |
| Thursday | 3 h | Remove one point of friction between landing page and first paid job |
| Saturday | 1 h | Pro support queue, asynchronous |

Support load in the model is customers x 0.15 tickets a month x 10 minutes: 1.10 hours a week at 191 customers and
1.77 at 307, so the Saturday hour is enough only up to about 170 customers. Both rates are assumptions. Track real tickets per customer from the first month; if it passes
0.2, spend the Thursday block on the top ticket cause until it drops.

## Launch-day switches

Billing is Stripe. Nothing is charged until these are done, in this order, the day the LLC certificate, EIN and bank
account exist:

1. **Create five Stripe prices** in the live account, each with the lookup key the catalog names
   (`catalog/pricing.json`); Stripe prices cannot be edited, so create them once, at these amounts:

   | Lookup key | Amount | Interval |
   |---|---|---|
   | `pro_monthly` | <!--price:pro.monthly-->$149<!--/price--> | month |
   | `pro_yearly` | <!--price:pro.yearly-->$1,490<!--/price--> | year |
   | `pro_extra_deployment_monthly` | <!--price:pro.extraMonthly-->$75<!--/price--> | month |
   | `pro_extra_deployment_yearly` | <!--price:pro.extraYearly-->$750<!--/price--> | year |
   | `enterprise_yearly` | <!--price:enterprise.yearly-->$9,000<!--/price--> | year (sent as an invoice, not sold in checkout) |

2. **Set the price variables on the portal** to the new Stripe price ids: `JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`,
   `JOOBQUI_STRIPE_PRO_YEARLY_PRICE`, `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE`,
   `JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE`, `JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE`.
3. **Switch to live mode**: `JOOBQUI_STRIPE_LIVE_MODE=true` with the live Stripe key. The portal refuses to start when
   the key's mode and this switch disagree, so a half-done switch cannot take payments.

Before that day: the legal pages are still a draft (`legalConfig.reviewed` is false in
`website/src/legal/legal-config.mjs`, and the site build lists the open placeholders). Have them reviewed, fill the
placeholders, and set it to true. `docs/control-plane/go-live.md` is the full runbook; this list is only what changes
on the day.
