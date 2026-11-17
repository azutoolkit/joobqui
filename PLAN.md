# JoobQ pre-launch plan

Tracks the six-phase pre-launch buildout across `joobq`, `joobq-pro` and `joobqui`. A box is ticked only when the work
is merged-ready and its tests pass. Last updated 2026-11-17.

## Decisions

- **Billing and licence: keep the current system.** Stripe stays; the existing Ed25519-signed Pro key (verified offline
  by joobq-pro, renewed by the portal) stays. No merchant-of-record webhook and no second key format.
- **Price (decided 2026-11-17).** Pro is <!--price:pro.monthly-->$149<!--/price--> a month or
  <!--price:pro.yearly-->$1,490<!--/price--> a year for one production application, fully self-serve. Extra production
  applications cost half (<!--price:pro.extraMonthly-->$75<!--/price--> a month), with no cap, granted by hand for now.
  Enterprise is published from <!--price:enterprise.yearly-->$9,000<!--/price--> a year, by invoice, with what exists
  today (unlimited applications, OIDC single sign-on, audit streaming). The ROI calculator uses the visitor's own costs
  and names no competitor price. Stripe prices are created at launch.
- **Nothing unmeasured is published.** Competitor prices, compute savings and benchmark results go on the site only
  after they are confirmed or measured.

## What the repositories already have (found in Phase 0)

- Website: Astro 7 + Tailwind 4 in `website/` (pricing cards, FAQ, console preview, SDK tabs, legal pages, link and
  price checks). Prices come from `catalog/pricing.json`.
- Nine languages: Crystal plus eight SDKs generated from `templates/sdks/` by `SdkGenerator`. They talk HTTP to the SDK
  gateway of a JoobQUI server.
- Licensing: offline Ed25519 verification in joobq-pro, portal-signed keys, trial keys (14 days), Stripe billing.
- Not present: an Elixir SDK, a free read-only console edition, an MCP server, SAML (OIDC only), `/healthz` and
  `/readyz`, `JQ-xxx` error codes, retry jitter, a cross-product benchmark suite.

## Phase 0: discovery

- [x] Map the repositories, versions, test runners and existing pricing
- [x] This plan

## Phase 5: financial command center (built first: no dependencies)

- [x] Model reproduces the baseline to the cent (ARPU $232.40, fee $11.94, net $220.46, 114 customers, $25,007.82)
- [x] Mode A (pre-tax) and Mode B (after-tax: LLC or S-corp salary split, 2025 federal + NJ estimate)
- [x] 24-month projection, price x churn matrix, support-load estimate
- [x] `tools/breakeven-simulator/index.html`: sliders, saved state, keyboard use, JSON and Markdown export
- [x] `docs/strategy/25k-owner-draw-master-plan.md`
- [ ] Run the simulator tests in CI (needs a workflow change, which needs the owner's approval)

## Phase 1: pricing and checkout

- [x] Decide the price (owner)
- [x] Catalog, generated copies, docs markers and pinned tests at the new prices
- [x] Pro extras without a commercial cap; Enterprise includes 100 deployments
- [x] Pricing cards and FAQ: one licence per deployment, yearly as the main button, Enterprise from a published price by invoice
- [x] Savings calculator above `#pricing`, from the visitor's own costs
- [x] Simulator and playbook rebased on the list price; launch-day switches written
- [ ] Legal pages reviewed by the owner or counsel (three sentences changed; the pages are still marked draft)
- [ ] Self-serve purchase of further deployments (new payment code: its own milestone)
- [ ] Checkout mode switch: waitlist with a 14-day trial key before launch, Stripe checkout after

## Phase 2: reliability and licensing

- [ ] Audit: reservation/ack/nack, dead-letter isolation, uniqueness atomicity, encryption round trip, SIGTERM drain
- [ ] Retry backoff with full jitter (joobq)
- [ ] `/healthz` and `/readyz`
- [ ] Error codes `JQ-101` to `JQ-599` with resolution URLs
- [ ] Licence expiry: confirm no job is dropped, warn in logs, lock Pro management actions in the console after grace

## Phase 3: Elixir SDK

- [ ] `templates/sdks/elixir/` + generator + conformance entry (generated into `sdks/elixir`, package `joobq_ex`)
- [ ] Elixir on the website (SDK tabs, console code switcher, docs quickstart)
- [ ] Oban migration guide

## Phase 4: acquisition

- [ ] Reproducible benchmark suite (`docker compose up`), results published only when measured
- [ ] Upgrade prompts in the console (depends on a free console edition: product decision)
- [ ] `/llms.txt` and `/llms-full.txt`
- [ ] Five migration and pain-point guides
- [ ] `/errors/JQ-xxx` reference
- [ ] Security and reliability brief; footer links to every legal page

## Phase 6: verification

- [ ] All suites green (`crystal spec`, `mix test`, website tests, link check)
- [ ] Launch readiness summary and the launch-day switches
