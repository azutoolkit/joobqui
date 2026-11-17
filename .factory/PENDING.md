# Pending items

Kept current as work proceeds: an item is added when it is found, moved to Done (with the commit) when it lands, and
removed from Done once it is no longer useful to see. Last updated 2026-11-17 19:30 UTC.

## Waiting on a decision

| # | Item | What is needed |
|---|------|----------------|
| 1 | **JoobQ 0.7.0 upgrade.** According to the SDK session (18:01 UTC), the owner decided 0.7.0 everywhere in strict lockstep and that session carries it as its version-sync run, which waits for a JoobQ Pro release that accepts JoobQ 0.7.0. Not this session's work any more | Site and docs copy from this session once it lands (versions, retry wording) |

## JoobQ 0.7.0 upgrade (stopped; nothing committed)

What is known:
- JoobQUI pins `joobq = 0.5.6`; JoobQ Pro (0.4.6 on master, 0.4.4 in JoobQUI's lock) requires `joobq >= 0.5.6, < 0.6.0`.
  So JoobQ Pro needs a release that accepts 0.7.0 before JoobQUI can move.
- JoobQ Pro and its specs **type-check** against JoobQ 0.7.0 with the requirement widened to `>= 0.7.0, < 0.8.0`.
  No test has run: the integration suite failed at link time (`libgmp` not installed in this container).
- JoobQUI was not type-checked against 0.7.0 (the run was interrupted).
- JoobQ 0.6 and 0.7 change behaviour JoobQUI depends on: queues are first in, first out; each process claims into
  its own processing list (`joobq:processing:<queue>:<owner>`); `JoobQ.config.queues` is the one queue registry;
  retries wait a random time; coded errors end with ` [JQ-n] <url>`; Redis 6.2+ is required.

Steps not started:
- [ ] Install `libgmp-dev` (or a test image) and run JoobQ Pro's suite against JoobQ 0.7.0; fix what fails
- [ ] Release a JoobQ Pro version that accepts JoobQ 0.7.0 (its repository is also being changed by the pre-launch session: licence grace)
- [ ] JoobQUI: `joobq = 0.7.0` and the new JoobQ Pro; type-check both programs; fix the SDK gateway, the Redis store and anything that reads processing lists
- [ ] JoobQUI's Crystal suite (`script/ci-specs`, needs PostgreSQL and Redis, 9 to 11 GiB to compile) and the golden contract (`spec/golden/`)
- [ ] JoobQUI `version: 0.7.0`; regenerate the SDKs (`sdk:generate`, twice: the second run must change nothing); SDK conformance
- [ ] Docs and site: versions in `website/src/data/site.config.ts` (`core`, `pro`, `sdk`), the Crystal install tab, `docs/site/best-practices.md`, README and OPERATIONS upgrade notes (0.5 workers must be drained before 0.6+ recovery is relied on)
- [ ] Publishing 0.7.0 SDKs to the registries is a separate, outward step: not to be done without being asked

## Coordination with the Software Factory session (Elixir SDK, branch `claude/zen-maxwell-52li42`)

- It owns `templates/sdks/**`, `sdks/**`, `src/services/sdk_generator.cr`, `examples/conformance/**`, `examples/quickstart/elixir`, `script/sdk-*`, the SDK workflows and the Elixir docs pages. This session owns `website/**`, pricing, copy, the rest of `docs/site` and this file
- Nobody bumps `shard.yml`'s version, the SDK version or the `joobq` / `joobq_pro` pins until the 0.7.0 decision
- Master is fast-forward only; each session tells the other before it pushes there
- Its work (15:28 UTC): everything under #109 (worker-side workflows, conformance and CI wiring, Hex, README), then the version sync and JoobQ 0.7.0 once the owner confirms the scope; it is writing a read-only plan for that
- Agreed by it (15:23 UTC): it reports the merge commit, package and registry status, minimum Elixir/OTP and the supported features when the SDK merges, and `workflows: true` waits for that; Elixir examples keep the region names `job-sealed`, `job-retry`, `job-delay`, `batch`, `wf-saga`; (changed 16:41 UTC) its branch edits `docs/site/index.md`, `docs/site/develop/index.md` and the docs' language counts itself, and adds `develop/elixir.md` and `develop/elixir-and-oban.md`: this session does not touch those two pages; it does not push to master without the owner's consent

## Follow-ups (no decision needed, not done yet)

- [ ] **CI run 299 on master (`8334b47`, the SDK session's merge: Hex publish workflow and the Elixir README) was queued at 18:50 UTC.** Run 298 for `807a9b7` was superseded and never ran; the last CI that passed on master is run 297 (`1c9d871`)
- [ ] **Elixir cannot be installed as documented yet.** `joobq_ex` is not on Hex, and the repository has no `v0.1.1` tag (no tags at all), so the git line in `docs/site/develop/elixir.md`, the Quickstart worker and the site resolves only after a release. The site says so. The Elixir README now shows the git line (on master, `8334b47`). The SDK session says the release will create one tag `vX.Y.Z` for the server and all nine SDKs, at 0.7.0: when it reports the tag, change the site's install line (`website/src/data/sdks.ts`) and SDK version (`site.config.ts`) to match
- [ ] **The versions change (`89abb4e`) is on the branch, not on master.** The built site is identical for today's pins, so it can ride along with the release or go earlier
- [ ] **The website is not rebuilt when only `shard.yml` or `shard.lock` changes.** `.github/workflows/website.yml` and the website's build filter in `render.yaml` do not list them. The site now reads its versions from those files, so a bump that touches nothing under `src/**`, `website/**` or `docs/**` would leave the live site on the old numbers. Adding the two paths is a CI and deploy configuration change: needs the owner's consent
- [ ] **Docs for the 0.7.0 release (drafted, not applied; nothing under `docs/site` can say this before the release).** `docs/site/operate/upgrading.md`, under "Order": "Coming from a server built on JoobQ 0.5: stop every `--worker` process of the old version before the first new process starts. From JoobQ 0.6 each process claims jobs into its own processing list and recovers only lists of processes that stopped answering; an old worker's jobs are in the shared list, which a new process does not recover." Then check against JoobQ's CHANGELOG at release time. `docs/site/develop/jobs.md` needs no change for retries: SDK jobs are re-enqueued by the gateway's own formula (`retry_delay_ms` in `src/services/api/resources/sdk_gateway.cr`, 2^attempt seconds up to an hour), not by JoobQ's retry middleware, unless the version-sync run changes that
- [ ] **Elixir caption after the first tag.** "Until the repository has the tag ..., use a path dependency" (`website/src/data/sdks.ts`) should go once the tag exists
- [ ] **Licence grace copy.** "7 days after the last check-in" (`pricing.ts`, `faq.ts`, `comparison.ts`) describes released behaviour; the pre-launch session is redesigning what happens after grace. Update when that ships
- [ ] **Harness-free samples for the Features page (needs a decision on size).** The page now says what the `report` calls are (`a30847b`). Removing them needs application-style example programs that the SDK suite also runs, in nine languages: region markers cannot do it, because some handlers (the sealed job) have no body but `report`. The SDK session declined it as outside #109
- [ ] **`sales@joobq.io`** is the Enterprise button's address; `site.config.ts` carries a TODO to confirm the mailbox exists
- [ ] **Support per tier** is undecided (`TODO(#61)` in `pricing.ts`, pinned by a test)

## Done (recent)

- Page per nav item, ten languages, Free card with all languages, copy audit: merged to master (`b760e0a`)
- Delivery claims (at least once; no deduplication or execution timeout in the open-source queue): on master (`88ee6f1`)
- Features examples and screenshots, the Languages worker tour, the SDK version banner: on master (`d22a9a0`)
- JoobQ README: no execution timeout, deduplication or throughput figure claimed: on JoobQ's master (`63e81d9`)
- CI passed on master for the merge (`b760e0a`, run 293), which includes the mailed "View Plans" link spec; Website and Docs passed for `88ee6f1`, Website for `927f038`; JoobQ's CI passed for `63e81d9`
- The Features page says what the `report` calls in its samples are, with a test that keeps the sentence true (`a30847b`)
- The Features note is on master (`1f61d51`): Website passed (run 111). CI passed for the commit before it (`da75456`, run 295)
- Elixir SDK merged to master by the SDK session (`1c9d871`). Site updated on the branch: Elixir with workflows, the git install line, tabs in the Languages worker tour, FAQ (`240a1bc`); website tests, build and link check pass
- The Elixir site update is on master (`807a9b7`): Website passed (run 113). For the SDK merge (`1c9d871`): CI (run 297), Website, Docs and the Elixir SDK workflow passed
- The website reads its versions from `shard.yml` and `shard.lock`, and words retries by the pinned JoobQ (`89abb4e`, branch only): the 0.7.0 release changes the site with no edit
