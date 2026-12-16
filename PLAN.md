# JoobQ pre-launch plan

Tracks the six-phase pre-launch buildout across `joobq`, `joobq-pro` and `joobqui`. A box is ticked only when the work
is merged-ready and its tests pass. Last updated 2026-11-17.

## Decisions

- **Free and MIT-licensed (supersedes the billing, licence and price decisions of 2026-11-17).** The server, the
  console, the SDKs and JoobQ Pro are free: no licence key, no licence portal, no billing, no tiers and no trial.
  Workflows, batches, single sign-on and audit streaming are on for everyone.
- **Nothing unmeasured is published.** Competitor prices, compute savings and benchmark results go on the site only
  after they are confirmed or measured.

## What the repositories already have (found in Phase 0)

- Website: Astro 7 + Tailwind 4 in `website/` (FAQ, console preview, SDK tabs, legal pages, link checks).
- Nine languages: Crystal plus eight SDKs generated from `templates/sdks/` by `SdkGenerator`. They talk HTTP to the SDK
  gateway of a JoobQUI server.
- Not present: an Elixir SDK, an MCP server, SAML (OIDC only), `/healthz` and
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

Dropped: the product is free, so there is no price, checkout or licence to sell. The pricing catalog and the checkout
code are removed.

## Phase 2: reliability

- [x] Retry backoff with jitter between one second and the exponential ceiling, on by default (joobq)
- [x] `/healthz` and `/readyz` on the engine's API server, answered without the management token (joobq)
- [ ] Error codes `JQ-1xx` to `JQ-5xx` with resolution URLs for the engine's own errors (joobq); Pro and the console later
- [ ] Audit: reservation/ack/nack on a crash, dead-letter isolation, uniqueness atomicity, encryption round trip, SIGTERM drain
- [ ] `/healthz` and `/readyz` on the console server (today only `/joobq/health/check` is public)

## Phase 3: Elixir SDK

- [ ] `templates/sdks/elixir/` + generator + conformance entry (generated into `sdks/elixir`, package `joobq_ex`)
- [ ] Elixir on the website (SDK tabs, console code switcher, docs quickstart)
- [ ] Oban migration guide

## Phase 4: acquisition

- [ ] Reproducible benchmark suite (`docker compose up`), results published only when measured
- [ ] `/llms.txt` and `/llms-full.txt`
- [ ] Five migration and pain-point guides
- [ ] `/errors/JQ-xxx` reference
- [ ] Security and reliability brief; footer links to every legal page

## Phase 6: verification

- [ ] All suites green (`crystal spec`, `mix test`, website tests, link check)
- [ ] Launch readiness summary and the launch-day switches
