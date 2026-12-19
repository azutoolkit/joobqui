# JoobQ pre-launch plan

Tracks the six-phase pre-launch buildout across `joobq`, `joobq-pro` and `joobqui`. A box is ticked only when the work
is merged-ready and its tests pass. Last updated 2026-11-17.

Since this plan was written: from JoobQ 0.9.0 JoobQ Pro is part of the open-source `joobq` shard and has no licence key.
The `joobq-pro` repository named below is no longer a dependency, and the Pro key is issued only for servers and workers
built before 0.9.0. Plans and prices are unchanged.

## Decisions

- **Billing and licence: keep the current system.** Stripe stays; the existing Ed25519-signed Pro key (verified offline
  by joobq-pro, renewed by the portal) stays. No merchant-of-record webhook and no second key format.
- **Price (decided 2026-11-17).** Pro is <!--price:pro.monthly-->$149<!--/price--> a month or
  <!--price:pro.yearly-->$1,490<!--/price--> a year for one production application, fully self-serve. Extra production
  applications cost half (<!--price:pro.extraMonthly-->$75<!--/price--> a month), as many as a customer asks for (decided 2026-11-19: no cap), granted by hand for now.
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
- [x] Pro extras capped at 3 (4 deployments in all, #94); Enterprise includes 100 deployments
- [x] Pricing cards and FAQ: one licence per deployment, yearly as the main button, Enterprise from a published price by invoice
- [x] Savings calculator above `#pricing`, from the visitor's own costs
- [x] Simulator and playbook rebased on the list price; launch-day switches written
- [ ] Legal pages reviewed by the owner or counsel (three sentences changed; the pages are still marked draft)
- [ ] Self-serve purchase of further deployments (new payment code: its own milestone)
- [ ] Checkout mode switch: waitlist with a 14-day trial key before launch, Stripe checkout after

## Phase 2: reliability and licensing

- [x] Retry backoff with jitter between one second and the exponential ceiling, on by default (joobq)
- [x] `/healthz` and `/readyz` on the engine's API server, answered without the management token (joobq)
- [ ] Error codes `JQ-1xx` to `JQ-5xx` with resolution URLs for the engine's own errors (joobq); Pro and the console later
- [ ] Audit: reservation/ack/nack on a crash, dead-letter isolation, uniqueness atomicity, encryption round trip, SIGTERM drain
- [ ] Licence grace in joobq-pro (decided 2026-11-17, not built): a paid key is honoured for 7 days after its expiry,
      restarts included, with a warning at each start; trial keys get none. Once lapsed, only new Pro work is refused
      (starting workflows, creating batches, creating or firing schedules, the metrics endpoints). Runs already in flight
      finish even after a restart, children and continue-as-new included, and timeouts, uniqueness and rate limits keep
      working, so no job fails because of the licence. A missing or forged key is still refused everywhere.
- [ ] Console follow-up for the grace rules: signal, cancel and read in-flight runs after a lapse
- [ ] `/healthz` and `/readyz` on the console server (today only `/joobq/health/check` is public)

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
