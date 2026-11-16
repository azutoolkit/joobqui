# From zero to $25,000 a month of owner pay

Internal plan for JoobQ, LLC (New Jersey, formation pending, pre-revenue). Every figure comes from the simulator at
`tools/breakeven-simulator/index.html`; open that file in a browser to change an assumption and
`node tools/breakeven-simulator/verify.mjs` to re-derive the tables below. Tax figures are 2026 planning estimates,
not tax advice.

## 1. What the repository already decides

| Fact | Where | Consequence for the plan |
|---|---|---|
| Pro is <!--price:pro.monthly-->$79<!--/price--> a month or <!--price:pro.yearly-->$790<!--/price--> a year: one deployment, unlimited seats, JoobQ Pro key included | `catalog/pricing.json` | Yearly is exactly two months free |
| Extra Pro deployments (up to 3) are <!--price:pro.extraMonthly-->$49<!--/price--> a month or <!--price:pro.extraYearly-->$490<!--/price--> a year each | same | The only expansion revenue that exists today |
| Enterprise is <!--price:enterprise.yearly-->$4,788<!--/price--> a year (<!--price:enterprise.monthlyEquivalent-->$399<!--/price--> a month): 10 deployments, single sign-on, sold by contact | same | Priced like a mid-tier plan, not like an enterprise contract |
| Only the self-hosted product is sold; the control plane is a licence portal | `render.yaml` | Marginal cost per customer is close to zero; there is no hosted tier to sell yet |
| Billing is Stripe with tax added at checkout; a 14-day Pro trial key exists | `docs/control-plane/go-live.md`, `website/src/data/pricing.ts` | Stripe fees, not Merchant of Record fees, are the default |
| Hosting is one Render starter web service, one small PostgreSQL and a static site | `render.yaml` | Fixed infrastructure is about 13 dollars a month |
| The 35,000 jobs a second figure "is not a v1 acceptance result" | `joobq/README.md` | No performance claim can be marketed until a benchmark is reproduced |

## 2. The money model

Owner pay is what is left after six deductions, in this order:

```
Gross MRR
  - payment fees          3.4% + 30 cents per transaction (Stripe + Stripe Tax); 5% + 50 cents on a Merchant of Record
  - infrastructure COGS   50 cents per self-hosted logo, 25 dollars per Enterprise logo (support tooling)
  - fixed opex            221 dollars of ledger lines + 100 dollars of GTM budget
  = LLC operating profit
  - operating buffer      10% of profit stays in the LLC
  - tax reserve           after-tax mode only
  = owner pay
```

Two definitions of "$25,000 a month":

- **Pre-tax draw.** The LLC must earn $27,778 a month ($333,333 a year) so that 90% of it is $25,000. Personal taxes
  come out of the draw afterwards: about $8,000 a month, leaving roughly $17,000.
- **After-tax cash.** The owner is taxed on all LLC profit, including the buffer that is never distributed. To keep
  $25,000 a month after federal income tax, New Jersey gross income tax and payroll taxes, the LLC must earn
  **$44,281 a month ($531,000 a year)**, with an S-corp election in place.

S-corp election: with a $90,000 salary and $3,000 a year of payroll and filing overhead, the election starts saving
money at about **$137,500 of annual profit**; at $333,333 it saves about $30,000 a year. Below that it costs money.
Elect when trailing profit passes roughly $140,000, and have a CPA set the salary: a low salary against a large
distribution is the thing the IRS examines.

### Baseline results

Defaults: 2.5% monthly logo churn (1.5% in Enterprise Anchor, 3% in Hybrid), 40% of Pro on yearly plans, 0.2 extra
deployments per Pro customer, one-time setup of $665.

| Preset | Fixed / mo | Break-even MRR (logos) | Pre-tax: MRR, ARR, logos | After-tax: MRR, logos | Replacement logos / mo | Target month, pre-tax |
|---|---:|---:|---|---|---:|---:|
| **License-First** (catalog prices) | $321 | $341 (4) | $29,841 · $358k · **277** = 254 Pro + 23 Enterprise | $47,367 · 439 | 6.5 | 33 |
| **Balanced Hybrid** (adds a hypothetical hosted tier at $299) | $501 | $572 (5) | $32,290 · $387k · **199** = 129 Pro + 54 Hosted + 16 Enterprise | $51,134 · 316 | 5.6 | 29 |
| **Enterprise Anchor** (Enterprise SLA at $1,250, 38% of logos) | $471 | $511 (2) | $30,643 · $368k · **59** = 36 Pro + 23 Enterprise | $48,546 · 93 | 0.8 | 19 |

What the table says:

1. **Break-even is trivial.** Four or five customers cover the company. The risk is never burn; it is time.
2. **At catalog prices the target is a 277-logo business** (439 after tax). With the baseline funnel (12 trials a
   month growing 8% monthly, 18% converting) License-First reaches $14,086 of MRR at month 24 and the target in
   month 33.
3. **Enterprise price is the lever.** The same owner pay takes 59 logos when 23 of them are $15,000-a-year contracts.
   Churn then costs under one logo a month instead of six or seven.
4. **A hosted tier is a worse trade than a higher Enterprise price.** It needs new infrastructure, on-call, and
   $45 a month per tenant, and still leaves 199 logos to win.

The sensitivity tab gives the logo count for any Pro price and Enterprise share. Two cells worth remembering: Pro at
$149 with the current mix needs 176 logos; Pro at $149 with 20% Enterprise needs 152.

## 3. Pricing decisions to make before launch

These are proposals. Nothing below is in `catalog/pricing.json`.

1. **Add an Enterprise SLA contract at $1,000 to $2,500 a month, billed yearly.** Keep today's Enterprise as the
   self-serve-ish step up. The SLA tier is today's Enterprise (single sign-on, 10 deployments, audit streaming to a
   SIEM, which the code already gates to Enterprise) plus a response-time commitment, a DPA, a security questionnaire
   answered, a named contact and invoicing by purchase order. The product work is done; the missing part is paper.
2. **Test Pro at $129 to $149 for new customers after the first 20.** Founding customers keep their price for life.
   Competing commercial queues sell their paid tiers per month in the low hundreds to high hundreds; check their
   current pages before quoting them. JoobQ Pro includes the console, workflows and eight SDKs in one price.
3. **Lead with yearly.** Yearly prepay funds the company a year ahead, and a yearly customer can only leave once a
   year. At the License-First target, yearly plans collect about $200,000 in advance per cycle.
4. **Stay on Stripe.** A Merchant of Record costs about 1.6 points more of revenue (roughly $540 a month at the
   target). It becomes worth it only if foreign VAT registration becomes a real burden.

## 4. The funnel, worked backward

To be at the target 18 months after launch, with wins held constant against churn:

| Step | License-First (277 logos) | Enterprise Anchor (59 logos) |
|---|---:|---:|
| Closed deals a month | 18.8 | 3.7 |
| Production trials a month (18% / 20% convert) | 105 | 18 |
| Docs and benchmark visitors a month (1.5% start a trial) | about 7,000 | about 1,200 |
| Afterwards, deals a month just to stay flat | 6.5 | 0.8 |

Rules of thumb for the top: a developer-infrastructure post that reaches the front page of a large forum brings a
few thousand visitors once; a benchmark or migration guide that ranks brings a few hundred a month for years. Seven
thousand qualified visitors a month is a multi-year content asset. Twelve hundred is four good pages. This is the
second reason to anchor on Enterprise: a solo founder can build the smaller funnel.

A trial is only worth counting when it reaches a first processed job on the customer's own Redis. Track that, not
sign-ups.

## 5. Why a team switches

**Negative net cost, shown on their bill.** "Your worker fleet shrinks by more than the licence costs." A team paying
for forty 2 GB worker containers that could run on ten saves several hundred dollars a month, more than a Pro
licence. This pitch needs numbers a stranger can reproduce, and today there are none: the README withdraws the old
throughput figure. So the benchmark suite is the first marketing asset, built before any claim is made:

- Same machine, same Redis with persistence on, same payload sizes, same job mix (no-op, 5 ms I/O, 50 ms CPU).
- Completed jobs a second, p50/p95/p99 latency from enqueue to completion, resident memory per worker process,
  Redis memory and commands per job.
- Against Sidekiq, BullMQ and Celery at their documented production settings, harness and raw results public.
- Publish the categories JoobQ loses. The audience will run it anyway.

**One job plane for a polyglot stack.** The SDK gateway serves TypeScript, Python, Go, Rust, Ruby, Java, PHP and .NET
workers on one queue, one console and one audit log. The buyer is a team with a Node or Rails API and Python
ML workers running two queue systems. Lead with the two-language quickstart, not with Crystal: most buyers will
never write Crystal, and the gateway means they do not have to.

**Flat price, your network.** Unlimited seats, no per-job or per-action metering, payloads that never leave the
customer's Redis, sealed fields the console cannot read. Against hosted workflow engines that bill per action, a
flat licence is something an engineering lead approves without procurement.

Who not to chase: teams happy on a single-language queue with no cost pain. Switching queues is risky work, and
"faster" alone does not start it.

## 6. The ladder

### Stage 0: waiting on the LLC (no money taken)

Until the Certificate of Formation, EIN and bank account exist, do not charge anyone or sign in the company's name.
Everything here is legal to do now:

1. Build and publish the benchmark harness and first results.
2. Publish three migration guides: from Sidekiq, from BullMQ, from Celery. Each maps concepts, shows the same job in
   both systems and gives a dual-run cutover plan.
3. Open a design-partner list: a form on joobq.io, then a call. Ask for a short non-binding letter of intent and
   offer a founding yearly price honored for life. Target ten letters.
4. Get an attorney's pass over the terms, licence agreement and DPA (`website/LEGAL_REVIEW.md` lists what is open).
5. Finish `docs/control-plane/go-live.md` in Stripe test mode, so launch day is a switch to live keys.
6. Line up what formation unlocks, in order: EIN, bank account, Stripe activation, NJ business registration, a CPA
   who answers the S-corp and sales-tax-on-software questions once.

### Stage 1: zero to break-even and the first $5,000 of MRR (no ad spend)

Break-even is four logos, so the design-partner list is enough to stop losing money in the first month.
$5,000 is about 46 logos at catalog prices, or 6 Pro customers plus 4 Enterprise SLA contracts.

- **Convert through the product.** The 14-day Pro trial key and the console's setup page are the conversion loop.
  The free tier is the open-source library; make the library's README, its REST API docs and its dead-letter
  documentation each point at the one thing the console does that the library cannot (triage, redrive, live KPIs).
- **One reproducible post every two weeks.** Benchmark deep dives ("what a 2 GB worker costs per million jobs in four
  runtimes"), failure-mode studies (what each queue loses on a worker kill, with the test), migration write-ups.
- **Ten hand-written messages a week.** To engineering leads who have said in public that their queue hurts: job
  posts that name Celery or BullMQ at scale, conference talks, issues on competing projects. Each message carries
  arithmetic about their setup and a link to the harness, and asks for a 20-minute call, not a sale.
- **Founding-customer onboarding by hand.** Every one of the first 20 gets a shared channel and a migration review.
  Their words become the case studies Stage 2 needs.

### Stage 2: $5,000 to $18,000 of MRR (self-serve and yearly prepay)

- Default the pricing page and every quote to yearly. Offer monthly customers the switch at month three.
- Sell extra deployments when a team adds staging or a second region; the portal already supports it by hand.
- Make procurement boring: a security page, the DPA on request, a W-9, invoices with a purchase-order field, a
  status page for the licence portal.
- Ship the polyglot wedge as content: "Python ML workers behind a Node API on one queue", with the repository.
- Run the Pro price test on new customers.
- Elect S-corp status when trailing twelve-month profit passes about $140,000.

### Stage 3: $18,000 of MRR to the target (Enterprise anchors)

Without anchors, the last $12,000 of MRR is another 110 Pro logos and seven replacement customers a month for
ever. With them it is eight to ten contracts.

- The offer: single sign-on with group mapping, audit log streaming, ten deployments, private registry tokens for
  the images, a support SLA with a response time, a DPA, yearly invoicing.
- The source: existing Pro customers that grew. Watch for a third extra deployment, a request for single sign-on, a
  security questionnaire: each is an Enterprise conversation.
- The constraint: support load. One founder can carry roughly 10 to 15 SLA contracts. Price for that, and cap it.
- Buy E&O and cyber insurance before the first contract that asks for it (about $150 a month, in the preset).

## 7. Weekly operating rhythm

About ten hours a week on go-to-market, under $250 a month in cash, engineering time protected.

| Day | Block | Output |
|---|---|---|
| Monday | Scoreboard (30 min), outbound (90 min) | Last week's numbers logged; ten researched messages sent |
| Tuesday | Content (2 h) | Benchmark run, guide section or post draft |
| Wednesday | Trials and customers (90 min) | Every trial answered; one onboarding call offered |
| Thursday | Content ships (2 h) | Published, then questions answered where developers ask them |
| Friday | Pipeline (90 min) | Enterprise follow-ups, yearly-switch offers, a call with every customer who left |

Leading indicators, one row a week:

| Indicator | Stage 1 goal | At the License-First target | At the Enterprise Anchor target |
|---|---:|---:|---:|
| Docs and benchmark visitors | 250 | 1,600 | 280 |
| New production trials | 3 | 24 | 4 |
| Trials that process a first job | 2 | 15 | 3 |
| Closed deals | 0.5 | 4.3 | 0.9 |
| New revenue on yearly plans | 40% | 40% | 60% |
| Enterprise conversations open | 1 | 3 | 5 |
| Logos lost, with a reason written down | all | all | all |

If trials are on plan and deals are not, the problem is activation or price. If visitors are on plan and trials are
not, the problem is the page between the benchmark and the trial key. Fix the earliest broken step first.

## 8. Risks the model does not hide

- **The baseline funnel is a guess.** There is no traffic or conversion history. Replace the trial, conversion and
  churn inputs with real numbers after the first eight weeks and re-read section 2.
- **Enterprise Anchor assumes 38% of wins are large contracts.** That is a sales motion, not a self-serve outcome.
  If it comes in at 15%, the target needs about 118 logos.
- **Sales tax.** A self-hosted licence is downloadable software, which many states tax. Stripe Tax collects it;
  registration thresholds per state are a question for the CPA.
- **One person.** Support for 277 logos and for 12 SLA contracts are both near the limit of one founder. The
  buffer line exists so the first contractor can be paid without touching owner pay.
