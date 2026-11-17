# Pending items

Kept current as work proceeds: an item is added when it is found, moved to Done (with the commit) when it lands, and
removed from Done once it is no longer useful to see. Last updated 2026-11-17 21:10 UTC.

## JoobQ 0.7.0 release (the Software Factory session's version-sync run)

The owner decided 0.7.0 everywhere in strict lockstep (the server and all nine SDKs, one tag `v0.7.0`), and that
session carries it: `script/bump X.Y.Z` is the only way to change the number and `script/version-check` (in CI, the
Website and Docs workflows too) verifies it. It waits for a JoobQ Pro release that accepts JoobQ 0.7.0. Master is
still 0.1.1 with JoobQ 0.5.6 and JoobQ Pro 0.4.4, and the repository has no tag.

What this session found before handing it over: JoobQ Pro type-checks against JoobQ 0.7.0 with its requirement
widened to `>= 0.7.0, < 0.8.0`, but no test ran here (`libgmp` is not installed in this container).

This session's part when the release is reported: the docs upgrade note and the Elixir caption (both under
Follow-ups), and a look at the live site (0.7.0 in the banner and hero, the randomized retry wording).

## Coordination with the Software Factory session (Elixir SDK, branch `claude/zen-maxwell-52li42`)

- It owns `templates/sdks/**`, `sdks/**`, `src/services/sdk_generator.cr`, `examples/conformance/**`, `examples/quickstart/elixir`, `script/sdk-*`, the SDK workflows and the Elixir docs pages. This session owns `website/**`, pricing, copy, the rest of `docs/site` and this file
- Nobody bumps `shard.yml`'s version, the SDK version or the `joobq` / `joobq_pro` pins until the 0.7.0 decision
- Master is fast-forward only; each session tells the other before it pushes there
- Its work (15:28 UTC): everything under #109 (worker-side workflows, conformance and CI wiring, Hex, README), then the version sync and JoobQ 0.7.0 once the owner confirms the scope; it is writing a read-only plan for that
- Agreed by it (15:23 UTC): it reports the merge commit, package and registry status, minimum Elixir/OTP and the supported features when the SDK merges, and `workflows: true` waits for that; Elixir examples keep the region names `job-sealed`, `job-retry`, `job-delay`, `batch`, `wf-saga`; (changed 16:41 UTC) its branch edits `docs/site/index.md`, `docs/site/develop/index.md` and the docs' language counts itself, and adds `develop/elixir.md` and `develop/elixir-and-oban.md`: this session does not touch those two pages. (20:55 UTC: by the owner's instruction this session removed `develop/elixir.md` and `develop/elixir-and-oban.md` and wrote the per-language install guide into `develop/index.md`; the SDK session was told before the push); it does not push to master without the owner's consent

## Follow-ups (no decision needed, not done yet)

- [ ] **Elixir cannot be installed as documented yet.** `joobq_ex` is not on Hex, and the repository has no `v0.1.1` tag (no tags at all), so the git line in `docs/site/develop/elixir.md`, the Quickstart worker and the site resolves only after a release. The site says so. The Elixir README now shows the git line (on master, `8334b47`). The SDK session says the release will create one tag `vX.Y.Z` for the server and all nine SDKs, at 0.7.0: when it reports the tag, change the site's install line (`website/src/data/sdks.ts`) and SDK version (`site.config.ts`) to match
- [ ] **CI on master**: the last run that finished is 301 (`0b8d20f`). Runs 303 to 305 were superseded by later pushes; run 306 (`ec12999`) was queued at 21:10 UTC and is the first to include the version-check spec changes of the docs install-guide commit (green here: `crystal spec spec/scripts`, 19 examples). Look at it before the next master push, which would cancel it
- [ ] **Docs for the 0.7.0 release (drafted, not applied; nothing under `docs/site` can say this before the release).** `docs/site/operate/upgrading.md`, under "Order": "Coming from a server built on JoobQ 0.5: stop every `--worker` process of the old version before the first new process starts. From JoobQ 0.6 each process claims jobs into its own processing list and recovers only lists of processes that stopped answering; an old worker's jobs are in the shared list, which a new process does not recover." Then check against JoobQ's CHANGELOG at release time. `docs/site/develop/jobs.md` needs no change for retries: SDK jobs are re-enqueued by the gateway's own formula (`retry_delay_ms` in `src/services/api/resources/sdk_gateway.cr`, 2^attempt seconds up to an hour), not by JoobQ's retry middleware, unless the version-sync run changes that
- [ ] **Elixir caption after the first tag.** "Until the repository has the tag ..., use a path dependency" (`website/src/data/sdks.ts`) should go once the tag exists
- [ ] **Licence grace copy.** "7 days after the last check-in" (`pricing.ts`, `faq.ts`, `comparison.ts`) describes released behaviour; the pre-launch session is redesigning what happens after grace. Update when that ships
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
- The website reads its versions from `shard.yml` and `shard.lock`, and words retries by the pinned JoobQ (`89abb4e`, on master): the 0.7.0 release changes the site with no edit
- Website passed for `0b8d20f` (run 116): the versions change and the Render build filter are live
- Features samples stay as tested code with the sentence explaining `report` (owner's decision, 19:58 UTC): no application-style examples, no filtering
- `script/version-check` no longer reads the website and runs in CI (the SDK session, `7cfd4bc`): 25 carriers, 0 problems on master
- Visual check of all seven pages at 390 and 1440 px in both themes (28 views, plus close-ups of the Elixir tabs, the Features note, the Free card and the banner): two problems found and fixed (`689c458`), nothing else off
- Features rows show every language (`798c9b7`): ten tabs for sealed fields, retries and delays; the nine SDKs for batches (Crystal runs them on the shard, said on the row); the queues row adds the SDKs' named rate limit. Crystal has no tested batch or rate-limit sample in this repository, so it has no tab on those two
- On master and live (`6e46015`, Website run 118 passed): the Pro pricing card without its top line, the two visual fixes, every language on the Features rows
- Docs: an install guide for every language on `docs/site/develop/index.md`; the Elixir and Elixir-and-Oban pages removed, links and sidebar fixed, old addresses redirect (`7a6f9fd`). `script/version-check` now has 21 carriers. What those pages said beyond install (every Elixir call, telemetry, the Oban comparison) is no longer on the docs site; the SDK's README covers the calls, nothing covers the Oban comparison
- Workflows page: four rows of examples in all ten languages with console screenshots, three of them new (`63abbb2`). The website's tests now require the regions `wf-steps`, `wf-parallel`, `wf-signal`, `wf-timer` and `wf-saga` in every conformance worker
- Live from passing builds: the docs install guide (`80b97ea`: Website run 119, Docs run 66) and the Workflows page examples (`ec12999`: Website run 120, Docs run 67)
