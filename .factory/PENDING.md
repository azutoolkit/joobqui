# Pending items

Kept current as work proceeds: an item is added when it is found, moved to Done (with the commit) when it lands, and
removed from Done once it is no longer useful to see. Last updated 2026-11-18 15:10 UTC. `sales@joobq.io` is confirmed as an alias of `support@joobq.io`; CI, Website and
Docs passed for `7a1169c`.

**The product is now free and MIT-licensed:** the licence portal, billing, Pro keys, tiers and the trial are removed
from the code. Items below about licensing, pricing, checkout or the portal (the "Licensing session" tickets, the
Enterprise order form, the Done entries on lapse and trial docs) are history, not open work.

## The 0.7.0 version number (the Software Factory session's run)

Master runs on JoobQ 0.7.1 and JoobQ Pro 0.5.0 since `7f1f2b6` (2026-11-17). The product version is still 0.1.1: the
0.7.0 number for the server and all nine SDKs comes with that session's `script/bump`, and the repository has no tag
yet. This session's part when it reports the bump and the tag: drop the "until the repository has the tag" sentence
from the Elixir install caption, and look at the live site (the banner and the Elixir tag line follow by themselves).

## Coordination with the Software Factory session (Elixir SDK, branch `claude/zen-maxwell-52li42`)

- It owns `templates/sdks/**`, `sdks/**`, `src/services/sdk_generator.cr`, `examples/conformance/**`, `examples/quickstart/elixir`, `script/sdk-*`, the SDK workflows and the Elixir docs pages. This session owns `website/**`, pricing, copy, the rest of `docs/site` and this file
- Nobody bumps `shard.yml`'s version, the SDK version or the `joobq` / `joobq_pro` pins until the 0.7.0 decision
- Master is fast-forward only; each session tells the other before it pushes there
- Its work (15:28 UTC): everything under #109 (worker-side workflows, conformance and CI wiring, Hex, README), then the version sync and JoobQ 0.7.0 once the owner confirms the scope; it is writing a read-only plan for that
- Agreed by it (15:23 UTC): it reports the merge commit, package and registry status, minimum Elixir/OTP and the supported features when the SDK merges, and `workflows: true` waits for that; Elixir examples keep the region names `job-sealed`, `job-retry`, `job-delay`, `batch`, `wf-saga`; (changed 16:41 UTC) its branch edits `docs/site/index.md`, `docs/site/develop/index.md` and the docs' language counts itself, and adds `develop/elixir.md` and `develop/elixir-and-oban.md`: this session does not touch those two pages. (20:55 UTC: by the owner's instruction this session removed `develop/elixir.md` and `develop/elixir-and-oban.md` and wrote the per-language install guide into `develop/index.md`; the SDK session was told before the push); it does not push to master without the owner's consent

## Launch tickets: the split proposed by the Software Factory session (2026-11-18 16:00 UTC)

The owner asked that session to drive the launch blockers and P1 tickets. Its proposed split, confirmed (2026-11-18) to this
session by the owner. Nothing goes to master without the owner's OK.

- This session (website and docs): #112 (grace and lapse docs; started), #119 (security and reliability brief, footer
  links to every legal page), #61, #79 (changelog, release notes, supported versions), #99 (pricing source of truth,
  with the licensing session), the `/errors/JQ-xxx` pages of #114 (from a registry file it will hand over), later #117,
  #118, #116
- Licensing session: #111, #94 to #96, #67, joobq-pro #46
- Software Factory session: #113, #114 (registry, SDKs, conformance), #64, #97, #78, joobq-pro #44 and #34, then #120
- The owner's: #62, #69, #71 to #74, #76, #77

## Follow-ups (no decision needed, not done yet)

- [ ] **Elixir, Java and .NET cannot be installed as documented by a customer:** their notes point at `azutoolkit/joobqui`, which is private (the tag `v0.7.2` exists, so the git line resolves for whoever can read the repository). Owner to decide: public mirror repositories (as Go and PHP have) or Hex, Maven Central and NuGet; and whether the site says "not yet available" meanwhile
- [x] **Elixir caption after the first tag:** removed, on master `01e1dc4`
- [ ] **Owner, once live:** open `https://joobq.io/errors/JQ-101` and confirm the bare domain redirects to www and keeps the path (this session cannot reach the live site)
- [x] **CI on master is green again:** run 332 (`d2e052a`, 2026-11-18 21:45 UTC) passed in full; it holds the image-check fix (`a2d43d9`, Software Factory session), the console fix (`47b3916`, licensing session), the SDK error codes and the Pro deployment cap. Runs 330 and 331 were replaced by newer pushes
- [x] **Pro deployment cap (#94) in the savings note and the FAQ:** on master `01e1dc4` (2026-11-18), Website run 148 passed
- [ ] **Family version 0.7.2: every registry the site names has it** (npm latest is 0.7.2 since the owner approved the staged publish, checked 2026-11-18; PyPI, RubyGems, crates.io, Packagist too). Done and on master `5353e30` (Website run 149, Docs run 89 passed): the Elixir caption no longer waits for the tag `v0.7.2` (the owner pushed it), and PHP installs with `composer require azutoolkit/joobq` (Packagist serves v0.7.2). **Owner decision open:** `azutoolkit/joobqui` is private, so the Elixir git dependency and the Java and .NET "copy from the joobqui repository" notes point at a repository customers cannot read (public mirrors or registries; Software Factory session's area, told 22:44 UTC). The Quickstart's PHP sample still copies `JoobQClient.php` by hand (examples/quickstart, Software Factory session's)
- [ ] **Company name "JoobQ LLC" (owner, 2026-11-19): on the branch, waits for the owner's "push".** One setting (`companyName` in `website/src/legal/legal-config.mjs`) now feeds the nine legal pages, the order form, the site footer ("© <year> JoobQ LLC"), the docs footer and an `Organization` metadata block; `LICENSE`, `website/LEGAL_REVIEW.md` and the strategy plan follow; `website/tests/company-name.test.mjs` fails when the name is typed anywhere else. Checked: website tests 62, build, links 0 bad, docs check, version check, footer at 1280 and 390 px in both themes. Open: the SDK licence files still name the owner personally with a personal email (`templates/sdks/*/LICENSE.j2`, Software Factory session told, next SDK release); `joobq-pro`'s notice says "JoobQ, LLC" and `joobq`'s names the owner personally (owner's call); the name must match the certificate of formation character for character
- [ ] **DPA rewritten as a support-only addendum (owner, 2026-11-19): on the branch, waits for the owner's "push".** `website/src/legal/data-processing-addendum.md` now opens with an architectural notice (self-hosted, no job data reaches JoobQ, licensing verified in the server and a check-in every 15 minutes) and covers only personal data sent in a support request; no placeholder left in its text. Aligned: Privacy Policy (role sentence, 30-day deletion of support attachments, IONOS row), Terms 3.6 (support material used only for support), the entire-agreement clauses of the Terms and the License Agreement, the Refund Policy note, the Subprocessor List (IONOS; Stripe and Render are not Subprocessors for Support Data), the order form, `LEGAL_REVIEW.md`. **Owner to confirm, each a promise a buyer can hold us to** (listed in `LEGAL_REVIEW.md`): every row of Annex II (disk encryption, MFA, written confidentiality, least privilege); deletion within 30 days; breach notice within 72 hours; the IONOS entity, its location and a data-processing agreement with it; counsel on the SCC choices and the liability cap. The prompt's "offline Ed25519 licensing with zero phone-home telemetry" was not written: the server checks in every 15 minutes. The header still shows the site-wide Effective-date placeholder and the draft banner
- [ ] **Mailing address on the website (owner, 2026-11-19): on the branch, waits for the owner's "push".** One setting (`legalConfig.postalAddress`) feeds the six pages' contact lines, the Privacy intro, Terms 10 notices, DPA Annex I and 12, and the Organization metadata. Open outside the website: the address in the Portal's emails (Software Factory session told) and in Stripe
- [ ] **Arbitration forum named (owner, 2026-11-19): AAA Commercial Arbitration Rules, Newark, New Jersey (Terms 7.3).** Counsel to confirm, with the consumer point in `website/LEGAL_REVIEW.md`
- [ ] **Audit clause groups A and B applied, and the 30-day deletion promise removed (owner, 2026-11-19).** Terms 1.2/2.7/3.4/4/6/8, Privacy 2 and legal bases, Refund 3 to 5, DPA 5 and 8.3; details and the owner facts still missing (Stripe emails, customer-portal cancellation settings, refund approval and response time) in `website/LEGAL_REVIEW.md`. Group C (arbitration, precedence, indemnity, 6.5 carve-outs, export, Portal grant, DPO) is not approved
- [ ] **Legal pages cut from ten to six (owner approved the plan, 2026-11-19): on the branch, waits for the owner's "push".** `/dmca` removed, the License Agreement merged into Terms 5.3 and 5.4, the Cookie Policy merged into Privacy 5.4 (`#cookies`), the Enterprise order form moved to `website/legal-drafts/` (sent on request). The four old addresses are redirect stubs (`redirects` in `website/astro.config.mjs`; `check-legal` and `tests/legal-footer.test.mjs` check them). Footer: the six pages, Security (the docs brief) and support@joobq.io. Placeholders site-wide went from 86 to 41. Open: the audit's clause rewrites (arbitration, indemnity, billing, trial, Pro-key wording, MIT boundary) wait for the owner; what was not carried over from the License Agreement and the counsel questions are in `website/LEGAL_REVIEW.md`; root `LICENSE` and `README.md` still link `/license` (redirects; Software Factory session told)
- [ ] **Legal placeholders filled from the owner's answers of 2026-11-19 (relayed by the Software Factory session; owner to confirm to this session): on the branch.** No street address (`mailingAddress` is "New Jersey, United States"; the "with its mailing address at" clauses are gone), effective date 2026-11-19, Postmark for the Portal's email (entity and location to confirm), retention written as today's behaviour with no invented periods (joobqui#122 tracks the automation). The DPA page now has no placeholder at all. **Conflict to settle:** the relayed answer says no "30 days" promise, while the owner's DPA brief asks for deletion of support data within 30 days; the 30 days stay in DPA Section 5 and Privacy 4.1 for support attachments only. **Counsel:** whether an email-only contact is enough (DMCA agent registration needs a street address; GDPR Art. 13; CAN-SPAM; notice address)
- [x] **Error-code pages after the Pro layer joined the registry (`eb59693`, #114 slice B):** 115 codes, each with its page, in the index (group "JoobQ Pro") and the sitemap; no edit needed. Checked 2026-11-19: website tests 58, build, links 0 bad, docs check, one Pro page and the index at 1280 and 390 px (no overflow); Website run 150 and Docs run 90 passed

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
- Docs for the move to JoobQ 0.7.1: the upgrade order and what changes (`docs/site/operate/upgrading.md`), whose retry delay is whose (`docs/site/develop/jobs.md`, the Features row) (`b44704b`). The site shows 0.7.1 / 0.5.0 and the randomized retry wording by itself. CI on master: runs 306 to 308 passed, including the version-check spec changes
- The support lines on the pricing cards and the sales-address note are on master (`4a43bf8`, pushed as `ddeea5c` with the owner's approval, 12:51 UTC); CI run 310 queued, Website run to confirm
- The announcement banner cannot drift from the running version: its number is `shard.yml`'s (already so), and now a test refuses a typed number and `pnpm build` checks the built page (`scripts/check-banner.mjs`). It reads v0.1.1 until `script/bump` sets 0.7.0
- CI passed for `ddeea5c` (run 310) and `a08cbbf` (run 312), Website for both (runs 124, 126); the owner confirmed the live pricing page and the wording "We work through your procurement process"
- Enterprise order form (owner, 2026-11-18): support is by email first with the details, then email or a live session on Zoom or Google Meet, 9:00 to 17:00 on working days; the term is 12 months or an agreed number of whole years
- Enterprise order form: hours are U.S. Eastern Time and no response time is promised (owner, 2026-11-18); all of it is on master (`7c33b2d`). "Working days" assumes Monday to Friday
- Enterprise order form: "We reply to your email within 24 hours" (`582306b`); the owner confirmed 24 hours as written (2026-11-18), pushed to master
- The Docs check on master failed (run 72) after the lapsed-key change: the gate did not know `Pro.permit!`. Fixed: `docs/scripts/sources.mjs` counts it, the three route notes in `docs/reference-data.yml` and the line in `docs/site/evaluate/licensing.md` say a lapsed key keeps rate limits and unique modes working. Website passed for the order-form commits (runs 127 to 130)
- `docs/site/operate/licence.md`, "JoobQ Pro after a lapse", rewritten from the licensing session's rules (withdrawn key against a key that expires by itself, the 7-day grace, what still works, what answers 402, schedules)
- #112 is on master (`18213b5`, owner's "push"): every page says the server keeps its last Pro key, and that capabilities and the banner are worked out at start
- #119, the owner's answers (2026-11-18): the licence stays RS256 and the brief says so; single sign-on is Enterprise only (feature matrix split into two rows, access, security and licensing pages say "Enterprise plan"); the licensing page lists the six check-in fields. On the branch
- Security reports go to support@joobq.io (owner, 2026-11-18): the open note in `SECURITY.md` is removed and `website/LEGAL_REVIEW.md` records it
- #119: footers link every legal page; the security and reliability brief (`docs/site/evaluate/security-and-reliability.md`, sources in `.factory/reviews/119-security-brief-sources.md`); the pricing page links it from its security strip (owner: "proceed to link", 2026-11-18). Response targets and supported versions wait for #71 and #79
- Error-code pages (#114, this session's part) are on master (`15a2aa8`, owner's "push"): `/errors` and `/errors/JQ-xxx` built from `errors/codes.json`, a build check and tests, the registry in the site's rebuild triggers. Later codes (SDK JQ-9xx, Pro JQ-6xx/7xx) need no change here; a new layer name needs one line in `website/src/lib/errors.mjs`
- Trial mode docs (#111, the customer pages) are on master (`c7235d6`, owner's "push"): the Quickstart, `licensing/pro-keys.md`, `licensing/index.md`, `evaluate/licensing.md`, `operate/licence.md` and the pricing page's trial line
