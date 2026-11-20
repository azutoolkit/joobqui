# Launch readiness

Part 2 of the launch gate ([#120](https://github.com/azutoolkit/joobqui/issues/120)). One page the owner reads before
signing off, and before any launch-day switch is flipped.

**Snapshot: 2026-11-19, about 00:10 UTC.** Everything below was read from GitHub (runs, issues, tags), the public package
registries and the repository at `eb5969335f`. Nothing was run on a customer's machine, in Stripe or on Render. Anything
that could not be read is marked **NOT YET** (a check that has not passed on these commits, with what has to run) or
**to confirm** (a fact nobody has verified). Nothing here is a green claim that a link does not back. Re-read the runs
marked in progress before signing: they were still running when this was written. **Update 2026-11-19, about 15:00 UTC:** the SDK
conformance and master CI results are filled in (section 1 and the section 2 rows); the commits table below is still the 00:10 UTC snapshot.

## 1. Commits and versions

One row per repository: the commit that would launch.

| Repository | `master` | Version and tag | Notes |
|---|---|---|---|
| `joobq` | `a40ee948e2c655f94941d594682dff7f4db4713c` | 0.7.2; tag `v0.7.2` is this same commit | CI run 10 published the GitHub release. Earlier tags `v0.7.0` (`cd394aa`), `v0.7.1` (`3ceb452`) |
| `joobq-pro` | `adf3d0ef2ef4450cd9b5b215aa028d2f5273d7c0` | 0.7.4; tag `v0.7.4` is this same commit | `adf3d0e` is the CI bot's `[skip ci]` commit that changes `shard.yml`'s version line and nothing else. The code is `f3cd50b` (CI run 65). Tags `v0.7.2` (`f175531`), `v0.7.3` (`98b503f`) also exist |
| `joobqui` (server, nine SDKs, portal, website, docs) | `eb5969335f9f34d5933deace8987ab6b057b6efc` | `shard.yml` 0.7.2; tag `v0.7.2` is `eb584ab3ef5048ca804b75367fddcd0df5af4dd4` | Locks `joobq` 0.7.2 and `joobq_pro` 0.7.4 |

**Decision needed (owner): the `v0.7.2` tag is 13 commits behind `master`.** The tag was pushed on `eb584ab`, and the image
`:v0.7.2` ([Release images run 1](https://github.com/azutoolkit/joobqui/actions/runs/44412409199), success) was built from it.
Which commit the SDK packages were published from was not checked. The tag's commit locks `joobq_pro` 0.7.2; `master` locks 0.7.4 and adds the Pro layer of the error
registry (JQ-601..760), the Pro deployment-cap wording (#94), the Request context docs page and the PHP install line. Either
launch from the tag (then `master` changes are not in the image customers pull) or cut a new tag from `master`. Registries
refuse a version twice, so a new tag means a new version (`script/bump`).

**Registries today** (public APIs, 2026-11-19 00:05 UTC):

| Registry | Package | State |
|---|---|---|
| npm | `joobq` | latest 0.7.2 (versions 0.1.0, 0.1.1, 0.7.2) |
| PyPI | `joobq` | 0.7.2 |
| RubyGems | `joobq` | 0.7.2 |
| crates.io | `joobq` | 0.7.2 |
| Packagist | `azutoolkit/joobq` | v0.7.2 |
| Go module proxy | `github.com/azutoolkit/joobq-sdk-go` | v0.7.2 |
| NuGet | `JoobQ` | not found (404) |
| Maven Central | `io.joobq:joobq` | not found (404 on `repo1.maven.org`; the search API was not reachable from here): to confirm |
| Hex | `joobq_ex` | not found (404). Published by hand only, see [#109](https://github.com/azutoolkit/joobqui/issues/109) |

The docs say to publish the SDKs after one green CI run that includes SDK conformance
(`docs/control-plane/go-live.md`, "After launch"). Conformance is green on `230c2ebb`, on the branch ([run 14](https://github.com/azutoolkit/joobqui/actions/runs/44533299013))
and on master ([run 15](https://github.com/azutoolkit/joobqui/actions/runs/44545601338), 2026-11-19, 14:36 to 14:53 UTC).
Both are after the 0.7.2 publish (crates.io shows 22:12 UTC on 2026-11-18); `230c2ebb` changes only the test harness and
the SDK licence files, no SDK code.

## 2. Part 1 checks on these commits

"Latest run" is the newest run on the SHA in section 1. A run on the branch `claude/zen-maxwell-52li42` counts for the same
content only because that branch is at `eb596933`, the same commit as `master`.

| Check | Covered by | Latest run on the SHA | Status |
|---|---|---|---|
| `joobq` CI on master: `scripts/run_integration.py`, no pending examples | `ci.yml`, job "Specs (no skips)" in two legs (legacy and URL connections) | [run 10](https://github.com/azutoolkit/joobq/actions/runs/44206353653) on `a40ee948`, success | Passed for what it runs. **NOT YET: Redis 7.4 and 4 worker threads.** The workflow pins Redis 8.0.6 and `CRYSTAL_WORKERS=1` only. Needs a leg with Redis 7.4 and one with 4 workers (open: joobq #53, #47), or the owner accepts Part 1's wording as not met |
| `joobq-pro` CI on master: suite four ways on both Redis versions; release job | `ci.yml`: "specs (Redis 8.0.6)", "specs (Redis 7.4.12)" (workers 1 and 4, legacy and URL, no skips), "DSL preview contracts", "Publish release" | [run 65](https://github.com/azutoolkit/joobq-pro/actions/runs/44416280030) on `f3cd50b`, success (4 of 4 jobs) | Passed. No run on `adf3d0e` itself: it is the `[skip ci]` version commit |
| `joobqui` CI: the spec groups through `script/ci-specs`, settings boot smoke, format | `ci.yml`: specs (api-a-l, api-m-z, control, golden, rest, boot-smoke), control plane job, format step in each | Branch [run 338](https://github.com/azutoolkit/joobqui/actions/runs/44421449799) on `eb596933`, success (all jobs; the two publish jobs skipped as designed on a branch). Master push [run 339](https://github.com/azutoolkit/joobqui/actions/runs/44425821134) on `eb596933`: success (00:03 to 00:30 UTC). Master push [run 340](https://github.com/azutoolkit/joobqui/actions/runs/44545595702) on `230c2ebb` (harness and SDK licence files only): success in 31 s because its path filter ran only the version check and the SDK mirror jobs; the spec groups were skipped by design. Master push [run 341](https://github.com/azutoolkit/joobqui/actions/runs/44549553195) on `86f0283` (the website branch merged with master, so the full job set ran): success, 14:58 to 15:23 UTC, with all six spec groups, the control plane job, `script/e2e` and the image builds. The three website-only pushes after it (`7b09f38`, `97dc9c5`, `5435a16`) ran only the Website workflow (runs [156](https://github.com/azutoolkit/joobqui/actions/runs/44552461418), [157](https://github.com/azutoolkit/joobqui/actions/runs/44554117706), [158](https://github.com/azutoolkit/joobqui/actions/runs/44554972112)): success. Master push [run 342](https://github.com/azutoolkit/joobqui/actions/runs/44559035532) on `48d31dd`: success. Master push [run 343](https://github.com/azutoolkit/joobqui/actions/runs/44560424654) on `b4f60ed` (the removal of the dormant code that could store customer connection details, merged with master): success, 16:16 to 16:40 UTC, all six spec groups, the control plane job, `script/e2e`, the image builds and the job "publish ghcr.io self-hosted image (master)", whose "Push :latest, :master and :sha-<12 characters>" step succeeded. Later master pushes, all success: [run 344](https://github.com/azutoolkit/joobqui/actions/runs/44577838668) on `ab505b4` (the postal address in the footer of every Portal mail, `JOOBQUI_MAIL_POSTAL_ADDRESS`), [run 346](https://github.com/azutoolkit/joobqui/actions/runs/44580885499) on `168bcb8` (per-call capabilities), [run 347](https://github.com/azutoolkit/joobqui/actions/runs/44583784613) on `b4a4e78`, [run 348](https://github.com/azutoolkit/joobqui/actions/runs/44590150775) on `86ccfeba` (no cap on additional Pro deployments) and [run 349](https://github.com/azutoolkit/joobqui/actions/runs/44636252979) on `9622cce4` (the Stripe custom domain, `JOOBQUI_STRIPE_HOSTED_DOMAIN`: Checkout and portal addresses on the account's custom domain such as `pay.joobq.io` were refused with `503 billing_redirect_invalid`; found in the first Stripe test and fixed). Run 345 was cancelled by a newer push. Owner variables on Render for these: `JOOBQUI_MAIL_POSTAL_ADDRESS` and, with a Stripe custom domain, `JOOBQUI_STRIPE_HOSTED_DOMAIN` | Passed on master for `9622cce4`. The self-hosted image was pushed by run 343; whether run 339 pushed it was not read here |
| `joobqui` Console: `pnpm typecheck && pnpm test && pnpm build && pnpm test:e2e` | `ci.yml` job "console (types, unit tests, builds, browser)": both type checks, unit tests, build, mock-mode browser tests, live-driver tests, control-plane console tests | Run 338, success | Passed on the branch run. Same as the row above for master (run 339) |
| `joobqui` `script/e2e` | `ci.yml` job "real stack (joobqui + Redis + Postgres + worker + browser)" | Run 338, success | Passed on the branch run |
| SDKs: `sdk:generate` with no diff, `script/sdk-conformance` (all languages), `script/sdk-package-check --require-all` | `sdk-conformance.yml`, **run on request only** (not part of CI) | Two green runs on the same commit `230c2ebb`: [run 14](https://github.com/azutoolkit/joobqui/actions/runs/44533299013) (branch) and [run 15](https://github.com/azutoolkit/joobqui/actions/runs/44545601338) (master): 10 languages, every scenario, the nine first-worker checks and `sdk-package-check --require-all` | Passed twice, which is Part 1's "run twice". The history: [run 10](https://github.com/azutoolkit/joobqui/actions/runs/44425857120) failed `php/slow_gateway` (1296 ms against 900 ms) and [run 11](https://github.com/azutoolkit/joobqui/actions/runs/44524455365) failed `go/slow_gateway` (902 ms), both timing limits tripping on a two-processor runner; `slow_gateway` now runs eight rounds. [Run 12](https://github.com/azutoolkit/joobqui/actions/runs/44528555040) then failed `sdk_header` in eight languages, because the harness read only the first 100 results of each language's queue and the longer `slow_gateway` pushed the later result past that page; the harness now reads every page. Both were test-harness faults, no SDK code changed. Tracked in [#123](https://github.com/azutoolkit/joobqui/issues/123) |
| Elixir SDK (`mix test`) | `elixir-sdk.yml`, on pushes touching `sdks/elixir/**` or `templates/sdks/elixir/**` | [run 97](https://github.com/azutoolkit/joobqui/actions/runs/44404250291) on `eb584ab`, success | Passed. No run on `eb596933` because none of those paths changed between the two commits (`git diff --stat eb584ab eb596933 -- sdks templates/sdks` is empty). Dispatch it once for a run on the exact SHA if the gate wants one |
| `script/version-check` (everything says 0.7.2) | CI job "one version everywhere"; also a step of the Website and Docs workflows | Docs [run 90](https://github.com/azutoolkit/joobqui/actions/runs/44425821147) and Website [run 150](https://github.com/azutoolkit/joobqui/actions/runs/44425821318) on `eb596933` (master push), both success; run 338 job success | Passed |
| Website tests, build, link check; Website workflow | `website.yml`: catalog check, script tests, `pnpm test`, `pnpm build`, `pnpm check:links` | Run 150 on `eb596933`, success | Passed |
| `script/docs-check`; Docs workflow | `docs.yml` | Run 90 on `eb596933`, success | Passed |
| Docker: `Dockerfile` and `Dockerfile.selfhosted` build | `ci.yml` job "docker image builds": both images, then the self-hosted image's version, user and health check | Run 338, success | Passed on the branch run. The tag build is [Release images run 1](https://github.com/azutoolkit/joobqui/actions/runs/44412409199), success |
| `deploy/selfhosted.compose.yml` comes up and `/readyz` answers | No workflow runs this file. `compose-smoke.yml` (on request) tests `compose.yml` with `deploy/compose.authly.yml`, the control plane on two replicas, and has **never run** (0 runs) | None | **NOT YET.** By hand: `docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env up -d`, take the setup code from `logs app`, then `curl localhost:<port>/readyz` (setup wizard answers `503 setup_required`, a configured server `200`). Optionally dispatch `compose-smoke.yml` for the portal |

**Failures and flakes (Part 1's two boxes).** Neither box can be ticked from here.

| Item | What is on record | Decision (owner) |
|---|---|---|
| `joobq-pro` signal spec (`spec/workflows/engine_spec.cr:69`) | Not found in any run or issue I could read. `joobq-pro` master runs [56](https://github.com/azutoolkit/joobq-pro/actions/runs/44165281406) (attempt 2) and [57](https://github.com/azutoolkit/joobq-pro/actions/runs/44172653296) failed on 2026-11-17; run 57 is the merge of #48 ("Fix a timing-dependent rate-limit spec that failed master CI") and failed itself; #49 ("Make the Prometheus allocation spec robust to background fibers") and everything after it, runs 58 to 65, are green. No issue for the signal spec exists in `joobq-pro` (12 open, none about it) | |
| Code that could store a customer's queue connection details | The website and the DPA say JoobQ never receives them. Nothing in `src/` stored them, but the code was still there: the `environments.sealed_credentials` store, the lease ports for a tenant job API, a recovery script that wrote the column, and documentation of `/v1/environments` routes that never existed in this build. | Removed in `b4f60ed` with their specs and the stale documentation. `spec/control_plane/no_customer_credentials_spec.cr` fails if any file under `src/`, `scripts/` or `script/` other than the table declaration and its model names `sealed_credentials`. The `environments` table and its column stay, unused and always empty (no migration; a later migration can drop the column). Specs: control, identity, db and rest groups pass locally and in [run 343](https://github.com/azutoolkit/joobqui/actions/runs/44560424654) | |
| `joobq` recovery gaps | Written in `docs/explanation/reliability-and-recovery.md`, "Known gaps": a claim whose Redis reply is lost (recovered at restart only); two processes sharing a host name and pid; queue names that extend another's during an upgrade from 0.5 (stop every 0.5 worker first) | |
| `joobq` P0 issues #49 (outcome not stored during a Redis outage) and #45 (keys under one namespace) | Still open and labelled `P0-launch-blocker` in `joobq`; last edited 2026-11-13, before 0.7.0 to 0.7.2. Whether 0.7.x fixed them was not checked | |

## 3. P0 launch blockers

Every open `P0-launch-blocker` in `joobqui` on 2026-11-19. "Remaining" is the owner's action as far as the issue and the
repository show it; I did not see Stripe, Render, a mailbox or counsel's files. The last column is the owner's.

| Issue | State | Remaining | Owner decision / date |
|---|---|---|---|
| [#61](https://github.com/azutoolkit/joobqui/issues/61) Final terms and privacy pages, sales mailbox, pricing claims | Open | Final Terms and Privacy text in the pages (comes with #69). `legalConfig.reviewed` is still `false` (`website/src/legal/legal-config.mjs`), so every legal page shows the draft banner. `sales@joobq.io` is an alias of `support@joobq.io` (`.factory/PENDING.md`, 2026-11-18): send a test message. The two pricing notes are answered and on master (support lines, "We work through your procurement process"); no TODO is left in `pricing.ts` or `site.config.ts`. Then check live `/terms` and `/privacy` | |
| [#62](https://github.com/azutoolkit/joobqui/issues/62) Pre-cutover validation drill | Open | The owner reported on 2026-11-16 that the drill was run by hand; no result is written down. The summary table at the end of `docs/runbooks/recovery-drill.md` is empty. Paste date, who, outcome and time per section (restore, secret rotation, identity key rotation, revocation, rollback, failure injection), have a second person reproduce one step, and close or file the `[GAP]` notes (OPERATIONS.md has no rollback section) | |
| [#67](https://github.com/azutoolkit/joobqui/issues/67) Stripe catalog and customer portal | Open | All in the Stripe dashboard. Compare the five test prices with `OPERATIONS.md`, "Stripe" (never compared since the price change), metadata, descriptions, tax category (accountant), portal (Pro monthly/yearly switch only, no quantity change, cancel at period end, links to `/terms` and `/privacy`), Stripe Tax, webhook and restricted key; run `docs/control-plane/stripe-test-runbook.md`; then repeat in live mode | |
| [#69](https://github.com/azutoolkit/joobqui/issues/69) Terms, Privacy, refund policy, DPA, subprocessors | Open | Drafts of all of them exist in `website/src/legal/` but are not reviewed. On master at `853725a` the site's own count is 19 placeholders (it was 41 before the clause groups; the owner then removed two provider questions, filled the dispute clause of Terms 7.3 with the AAA Commercial Arbitration Rules and a seat in Newark, New Jersey, and dropped the blank indemnity section 6.7). The pages are now six (Terms, Privacy, Refund, DPA, Subprocessors, Acceptable Use): the License Agreement, Cookie Policy and DMCA pages were merged or cut, the order form is unpublished, and `/license`, `/cookies`, `/dmca` and `/order-form` redirect. Still open: the clauses the owner has not decided (precedence, indemnity and its exceptions, export, Portal access grant, data protection officer line), owner facts listed in `website/LEGAL_REVIEW.md`, and counsel sign-off, then `reviewed: true`. The pages stay `noindex` while it is `false` | |
| [#71](https://github.com/azutoolkit/joobqui/issues/71) Disclosure policy and alert triage | Open | `SECURITY.md` is on master in `joobqui` and in `joobq`; `website/public/.well-known/security.txt` is on master (expires 2027-11-16). Left to the owner: test message to `support@joobq.io` (reports go there, owner 2026-11-18); confirm `security.txt` is live at `https://www.joobq.io/.well-known/security.txt` (to confirm); triage the Dependabot alerts (13 on 2026-11-13: 1 high, 9 moderate, 3 low; not recounted); secret scanning and push protection; check `joobq-pro` stays private and the Render and CI tokens read only it | |
| [#72](https://github.com/azutoolkit/joobqui/issues/72) Security review of licensing, entitlement and billing | Open | A first static pass by three read-only reviewers is done: the high finding (#100) and the mediums (#101 to #105, #108) are closed; [#106](https://github.com/azutoolkit/joobqui/issues/106) (low and info) is open with G7 (licence checked only when the WebSocket upgrades) deferred. #72 asks for a second engineer or an outside firm on the token and enrollment parts and a dated report with no high finding open: not done. #106 lists what the pass did not cover (`pro_crypto.cr`, `join.cr`, device session, `/oauth/*`, others) | |
| [#73](https://github.com/azutoolkit/joobqui/issues/73) Monitoring, alerting and status page for the portal | Open | `OPERATIONS.md`, "Monitoring and alerting for the portal" has the alert catalogue (P1 to P11), the two queries and the status page text, with every `[OWNER: ...]` blank and the owner checklist unticked. Nothing in the repository or the issue says an uptime monitor, log stream, pager or status page exists. Footer and Terms links to a status page are not made | |
| [#74](https://github.com/azutoolkit/joobqui/issues/74) Production backups for the portal database | Open | Owner on 2026-11-16: backups are manual, no high availability. Open: automated backups and point-in-time recovery on the plan, a second encrypted copy outside Render, recovery point and time, an off-Render copy of the keys (identity signing key and ring, Pro signing key, `JOOBQUI_SECRETS_KEY`, `JOOBQUI_ENCRYPTION_KEYS`), a failed-backup alert, one dated restore from a real production backup. `OPERATIONS.md`, "Backups and recovery for the portal" still has `[OWNER]` blanks | |
| [#111](https://github.com/azutoolkit/joobqui/issues/111) Pro trial on the key alone, checkout mode switch | Open | Built and documented on master. Checked on `eb584ab` ([comment](https://github.com/azutoolkit/joobqui/issues/111#issuecomment-6992592949)): trial-mode start, `/healthz`, `/api/v1/license`, first-worker conformance in Python, TypeScript, Ruby and Go, banner, Settings card and setup page in Chromium. **Not checked:** pasting a key on the setup page in a browser, connecting a paid licence from a trial server against a real portal, the three trial mails through real SMTP, the other five SDK languages. Owner: set the pre-launch environment (section 4, step 0); the portal deploy applies migration `20261118000001`; accept or have run the unchecked items | |
| [#120](https://github.com/azutoolkit/joobqui/issues/120) This gate | Open | This page, the one remaining **NOT YET** row in section 2 (the self-hosted compose file by hand), and the sign-off below | |

Also open as `P0-launch-blocker` in `joobq`: #49 and #45 (section 2, last table). `joobq-pro` has none open.

## 4. Launch-day switches, in order

From `docs/strategy/25k-owner-draw-master-plan.md` ("Launch-day switches"), `docs/control-plane/go-live.md`,
`docs/control-plane/deployment.md`, `render.yaml` and #67 / #111. Master plan: nothing is charged until the Stripe steps are
done, "the day the LLC certificate, EIN and bank account exist". All Render values are on the service
`joobqui-control-plane` (`app.joobq.io`). **Both Render services auto-deploy on every push to `master` that touches their
paths** (`render.yaml`: `autoDeploy: true`; the portal also runs `joobqui-control-plane migrate` first), so no unrelated
push to `master` during the launch window.

| # | Switch | Who | How | Undo |
|---|---|---|---|---|
| 0 | **Pre-launch state, before anything is announced.** Trial phase: sign-up open, checkout closed | Owner; an engineer commits `render.yaml` | `JOOBQUI_CHECKOUT_MODE=closed` (set it explicitly: **the default is `open`**, and `render.yaml` does not set it, so checkout is open wherever Stripe is configured). `JOOBQUI_SIGNUP_POLICY=open` is a commit in `render.yaml` (the Blueprint owns it; it is `closed` there now) and needs Authly and SMTP. Check: `joobqui-control-plane doctor` prints `"signup":"open"`; `POST /v1/licensing/checkout` answers `409 checkout_not_open`. What is set on Render today: to confirm | Revert the `render.yaml` commit (sign-up closed again); checkout stays closed while the variable is `closed` |
| 1 | **Legal pages out of draft** | Owner and counsel decide; an engineer commits | Fill every `[PLACEHOLDER: ...]` (`website/LEGAL_REVIEW.md` lists them), set `reviewed: true` in `website/src/legal/legal-config.mjs`; Website workflow builds, Render redeploys `joobq-website` | `git revert` the commit and push: the banner and `noindex` come back after the next deploy |
| 2 | **Five live Stripe prices**, live webhook, customer portal, restricted key, Stripe Tax | Owner, Stripe dashboard (live mode) | Lookup keys and amounts exactly as in `catalog/pricing.json` (`pro_monthly`, `pro_yearly`, `pro_extra_deployment_monthly`, `pro_extra_deployment_yearly`, `enterprise_yearly`; Enterprise is invoiced, not in Checkout). Webhook `https://app.joobq.io/billing/stripe/webhook`, API `2024-06-20`, the seven events in `go-live.md` 4.4. Stripe prices cannot be edited, so create them once | Archive the prices and disable the webhook endpoint in Stripe (to confirm in the dashboard); nothing on the portal reads them until step 4 |
| 3 | **Clear test purchases** | Owner | An organization that bought in test mode cannot buy live (its test customer id does not exist there): start live on a database with no test purchases, or delete those organizations (`go-live.md` 4.4, "Before step 8") | None: do it from a backup taken first (#74) |
| 4 | **Portal on live Stripe, checkout still closed** | Owner, Render environment (the price ids are plain values in `render.yaml`: a commit; the keys are `sync: false`: dashboard) | Set the five live `price_...` ids (`JOOBQUI_STRIPE_PRO_MONTHLY_PRICE`, `_PRO_YEARLY_PRICE`, `_ENTERPRISE_YEARLY_PRICE`, `_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE`, `_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE`), the live `JOOBQUI_STRIPE_SECRET_KEY` and `JOOBQUI_STRIPE_WEBHOOK_SECRET`, and `JOOBQUI_STRIPE_LIVE_MODE=true` (a commit: it is `"false"` in `render.yaml`). The portal refuses to start when the key's mode and the switch disagree, so a half switch cannot take payments. Check: `doctor` prints `"billing":"live"` and lists the add-on keys | Put the test ids, test keys and `JOOBQUI_STRIPE_LIVE_MODE=false` back; Render keeps the previous deploy if the new one fails its health check |
| 5 | **Tags and packages** | Owner; the Publish SDKs workflow | `v0.7.2` is pushed and its images are published. npm, PyPI, RubyGems, crates.io, Packagist and Go are at 0.7.2 (section 1). Still not published: NuGet, Maven Central, Hex (by hand only: Actions > Publish SDKs with `hex` and `hex_publish`, after approval of the `sdk-publish` environment). Decide first whether `master` needs a new tag (section 1) | Registries refuse a version twice and most do not unpublish; only Hex's limit is in the repo (a release can be reverted within one hour). Others: to confirm. A bad package is fixed by a new version |
| 6 | **Open checkout** | Owner | `JOOBQUI_CHECKOUT_MODE=open` on Render (an environment value, no commit; Render redeploys). `POST /v1/licensing/checkout` then sells Pro monthly and yearly; Enterprise stays by invoice | `JOOBQUI_CHECKOUT_MODE=closed`: nothing is sold; sign-up, the trial, existing subscriptions, webhooks and the billing portal are unaffected (`deployment.md`) |
| 7 | **One real purchase and a refund** | Owner | `go-live.md`, "After launch". Watch `control_audit` and the Stripe dashboard (section 6) | Refund in Stripe; `docs/control-plane/support-and-billing-runbook.md` section 4 |
| 8 | **Announce** (site banner, posts, mail) | Owner | Not documented in the repository: to confirm what changes on the site (the banner reads the version from `shard.yml`) | to confirm |

## 5. Not in the launch

`P2-post-launch` issues, open today:

| Repository | Issues |
|---|---|
| `joobqui` | [#121](https://github.com/azutoolkit/joobqui/issues/121) SDKs carry the ambient request context onto every enqueue (the behaviour is documented only; no hook, no automatic `traceparent`); [#118](https://github.com/azutoolkit/joobqui/issues/118) six migration and pain-point guides; [#117](https://github.com/azutoolkit/joobqui/issues/117) `llms.txt`; [#116](https://github.com/azutoolkit/joobqui/issues/116) reproducible benchmarks (no benchmark number is published until it is measured); [#115](https://github.com/azutoolkit/joobqui/issues/115) self-serve extra deployments (an operator adds them by hand; Pro has no product cap, only a technical ceiling of 100 against typos, no migration, shipped in `86ccfeba`, [run 348](https://github.com/azutoolkit/joobqui/actions/runs/44590150775) success); [#98](https://github.com/azutoolkit/joobqui/issues/98) raw OpenSSL error for a refused TLS Redis certificate, uncapped setup checks; [#80](https://github.com/azutoolkit/joobqui/issues/80) launch materials and website analytics |
| `joobq` | #67 error recording forks a process per failure; #65 recovery how-to matches 0.6; #64 delayed and retry jobs promoted at the rate they fall due; #60 minimum versions for redis and cron_parser; #59 is `Store` an extension point; #58 inert config knobs; #57 requiring joobq reconfigures logging; #53 CI leg with several worker threads; #51 one reference benchmark |
| `joobq-pro` | #30 Prometheus metrics and OpenTelemetry traces for the workflow engine |

Known gaps in what ships, beyond the label:

- **Hex release:** [#109](https://github.com/azutoolkit/joobqui/issues/109) is open (no priority label). `joobq_ex` is not on Hex and the install line is a git dependency; `azutoolkit/joobqui` is private, so the Elixir git line and the Java and .NET "copy from the repository" notes point at a repository customers cannot read (owner to decide: public mirrors or registries). NuGet and Maven are not published either.
- **Outsider run:** [#78](https://github.com/azutoolkit/joobqui/issues/78) (time a new customer from sign-up to first connected worker) is open, `P1-should-fix`. The nearest evidence is the first-worker conformance run on the trial key in four languages (#111 comment).
- **Other open `P1-should-fix`:** [#114](https://github.com/azutoolkit/joobqui/issues/114) error codes everywhere, [#106](https://github.com/azutoolkit/joobqui/issues/106), [#79](https://github.com/azutoolkit/joobqui/issues/79) changelog, release notes and supported versions, [#77](https://github.com/azutoolkit/joobqui/issues/77) load test of check-in and webhook paths, two replicas, [#76](https://github.com/azutoolkit/joobqui/issues/76) support and billing runbook (the runbook is on master; its "Done when" run by someone who did not write it is not recorded).
- **Not observable on the portal** (`OPERATIONS.md`, "Gaps"): no request, check-in or webhook counters; `/metrics` has one gauge; `doctor` does not read `JOOBQUI_SECRETS_KEY` or the Pro signing key and nothing runs it on a schedule; no certificate or backup-age signal; no status page.
- **A customer server restarted during a portal outage has no grace** (the last check-in time is in memory): its console locks at once; its workers keep running.
- **Trial servers are not counted by the portal**: one trial key can run more than one server for its 14 days (accepted with "key only", #111).

## 6. First-week watch list

Every licensed server checks in every 15 minutes and keeps its console for 7 days without the portal, so the portal is the
thing to watch. From `OPERATIONS.md` ("Monitoring and alerting for the portal", "Alert catalogue"). Today only the signals
marked yes exist in code; the rest are proxies.

| What | Where to look | Looks wrong when |
|---|---|---|
| Portal up (P1) | `GET https://app.joobq.io/health/ready` (and `/health/live`) | `503`, or `ready` missing; `/health/live` 200 with `/health/ready` 503 means the database |
| Website (P2) | `https://joobq.io` | not `200` after the redirect |
| 5xx (P5) | Render request log; log lines `"event":"http_request","level":"error"` | any burst |
| Stripe webhooks (P6) | Stripe dashboard, endpoint `https://app.joobq.io/billing/stripe/webhook`; `control_audit` rows `billing.verification` with `unavailable` | any failed delivery |
| Maintenance re-read (P7) | the staleness query in `OPERATIONS.md`; log `maintenance_failed` | query above 0 for long |
| Check-ins (P8) | Render log for `POST /v1/licensing/heartbeat`; the silent-deployments query | many organizations silent at once (one is a customer's own outage) |
| Deploy and secrets (P10) | Render deploy failures; `configuration_error`, `licensing_configuration_error`, `Pro tokens will not be issued`; `joobqui-control-plane doctor` | any |
| Backups (P11), certificates (P9) | nothing in the repository: external checks, **not set up** | |
| Metrics | `GET /metrics` with the `JOOBQUI_METRICS_TOKEN` bearer: only `joobqui_control_ready` | `0` |
| Billing cases | `docs/control-plane/support-and-billing-runbook.md`: failed payments, refunds, disputes, cancellations, extra deployments, Enterprise licences | |
| Trials and purchases | `control_audit` (`pro.key.trial`, `billing.checkout`), `billing_accounts` | a purchase that did not make a licence |

Mailboxes: `support@joobq.io` is the address for support, billing, privacy, security, abuse and DMCA in
`legal-config.mjs`; `sales@joobq.io` is an alias of it. `legal-config.mjs` points privacy, billing, security, abuse and DMCA at the same address; whether `legal@` or `security@` exist as
mailboxes of their own is to confirm (#69 and `website/LEGAL_REVIEW.md` expect them). Enterprise order form: replies within 24 hours (owner, 2026-11-18). Mail deliverability (#75) is closed.
Who is paged, severity scale and response targets are blank in `OPERATIONS.md` (`[OWNER: decide]`).

## 7. Rollback to the pre-launch state

Only what the repository documents.

| What | How | Source |
|---|---|---|
| Stop selling | `JOOBQUI_CHECKOUT_MODE=closed` on Render. Checkout answers `409 checkout_not_open` and the plan list is empty (`checkout_open: false`); sign-up, trial, existing subscriptions, webhooks and the billing portal keep working | `docs/control-plane/deployment.md` |
| Close sign-up | Set `JOOBQUI_SIGNUP_POLICY` back to `closed` in `render.yaml` and push (the Blueprint owns it): `POST /auth/signup` answers `403 sign_up_closed` | `render.yaml`, `go-live.md` 4.5 |
| Back to Stripe test mode | Test price ids, test keys and `JOOBQUI_STRIPE_LIVE_MODE=false`. Customers who paid live keep their licences; their subscriptions are in the live Stripe account and a refund is made there | `OPERATIONS.md`, "Stripe" |
| Portal code or database | Roll back **by image**, never by `down` migration: select the previous release tag or digest. Take a backup first. If the older code cannot run on the newer schema, restore the dump. Old code writes `tier='team'` or `'starter'` back on Stripe events (see the Starter and Team retirement notes in `OPERATIONS.md`). `OPERATIONS.md` has no rollback section of its own (`recovery-drill.md` section 5 `[GAP]`); no rollback has a recorded run (#62). Render's own "roll back to a previous deploy": to confirm | `docs/control-plane/control-plane-operations.md`, "Upgrade and rollback" |
| Website and docs | `git revert <commit>` on `master` and push: `joobq-website` auto-deploys on its `buildFilter` paths (`website/**`, `docs/**`, `errors/**`, `src/**` and others). Draft banner for the legal pages returns with `reviewed: false` | `render.yaml`, `website/MAINTAINING.md` |
| Self-hosted image | Customers pin `:vX.Y.Z` or `:sha-...`; `:latest` follows master. Point them at the previous tag; the server never undoes a migration (`docs/site/operate/upgrading.md`) | `OPERATIONS.md`, "Deployment state" |
| SDK packages | Not reversible by the repository's own runbook, except Hex within one hour. Fix forward with a new version | `docs/control-plane/sdk-publishing.md` |
| Customer-facing wording of an outage | `docs/runbooks/incident-template.md`; status page text in `OPERATIONS.md` ("Workers keep running; do not restart console servers") | `OPERATIONS.md` |

## Owner sign-off

Fill in; no box here has been ticked for you. The gate asks for sign-off on this issue before any switch in section 4 is
flipped.

**Commits being launched** (owner writes the SHAs after the decision in section 1):
`joobq` `________`  `joobq-pro` `________`  `joobqui` `________`  tag `________`

- [ ] Section 2: the remaining **NOT YET** row has a run on these commits (`deploy/selfhosted.compose.yml` by hand), or is accepted below. Master CI (run 339) and SDK conformance (runs 14 and 15 on `230c2ebb`) are done
- [ ] Section 2: Redis 7.4 and 4-worker legs of `joobq` CI run, or Part 1's wording accepted as met by `joobq-pro` alone
- [ ] Section 1: tag versus `master` decided (the `v0.7.2` tag is 13 commits behind)
- [ ] Section 2: decision recorded for the `joobq-pro` signal spec, the `joobq` recovery gaps and `joobq` P0 #49 and #45
- [ ] Section 3: every P0 closed, or accepted by me with a date in its row
- [ ] Section 4 step 0 is true on Render today (checkout closed, sign-up open) — what is set now: ________
- [ ] Legal pages reviewed by counsel and `reviewed: true` merged (#61, #69)
- [ ] Stripe live catalog matches `catalog/pricing.json` (#67)
- [ ] Alerts, status page and a restore from a production backup exist (#73, #74)
- [ ] Rollback in section 7 understood; who flips `JOOBQUI_CHECKOUT_MODE=closed` if needed: ________
- [ ] No unrelated push to `master` during the launch window

Accepted risks (one line each, with date): ________________________________________________

Owner: ________________   Date: ________________   Decision: go / no-go / go with the risks above
