# Marketing factory: plan

Planning document, 2026-11-28. Nothing in it is built yet. It describes the system that runs the GTM plan
([#143](https://github.com/azutoolkit/joobqui/issues/143)) every week and measures whether it brings paying
organizations, with Claude Code doing the production and the counting and the founder doing what only a person can do.

It adds no new strategy: the personas, phases and channels are the ones of #143 to #174. It adds the machinery those
issues assume and nobody has built: a queue, stations that work it on a schedule, checks, a funnel ledger and a weekly
review that can be read in ten minutes.

## 1. What the factory is for

One number: **paying organizations**. `docs/strategy/25k-owner-draw-master-plan.md` puts the target at 191, and says a
24-month path needs about 9.4 new paying organizations a month. Every station below exists to move one stage of the
funnel towards that number, and is judged by that stage's count.

**Where it starts from** (measured 2026-11-28):

- A search for "joobq" returns the GitHub repository and an old Azu docs page. joobq.io is not in the results.
- `azutoolkit/joobq` has 36 stars. The SDK repositories have none.
- The website has no analytics, so stages 0 to 2 below have no numbers at all.
- Phase 1 of the GTM plan (#144) has 3 of 18 issues closed.

So the factory's first product is measurement, and its second is reach. It does not start by optimising a funnel
nobody has entered yet.

## 2. The funnel

Nine stages. Stages 3 to 8 can be counted today from tables the portal already keeps for licensing; stages 0 to 2
cannot be counted at all.

| # | Stage | An organization or visitor counts when | Source | Today |
|---|---|---|---|---|
| 0 | Reach | A page is shown or clicked in search; a link elsewhere is followed | Search Console, Bing Webmaster, referrers | Not registered |
| 1 | Visit | A visitor loads a page of joobq.io | Site analytics (#159) | None |
| 2 | Intent | They view pricing or the quickstart, copy the start command, or click a trial button | Site analytics events (#159) | None |
| 3 | Sign-up | An organization is created | `organizations.created_at`; `terms_acceptances` with context `signup` | Countable |
| 4 | Trial | The 14-day trial is started | `billing_accounts.pro_trial_issued_at` | Countable |
| 5 | Connected | Its first server connects | `licensed_deployments.created_at`; audit `license.deployment.connect` | Countable |
| 6 | Active | A check-in reports workers | `pro_usage_reports.worker_count`; `licensed_deployments.last_heartbeat_at` | Countable |
| 7 | Paid | A checkout is verified | audit `billing.checkout`; `billing_accounts.verified_at`, `paid_until` | Countable |
| 8 | Kept | Still paying after 30 and 90 days; extra deployments | `billing_accounts.paid_until`, `extra_deployments` | Countable |

Rules for the numbers:

- **Counts only.** The factory reads how many organizations reached a stage in a week. No station reads account
  emails, and none can read job data: that never leaves a customer's network.
- **No invented rates.** The master plan's rates (4% and 3%) are assumptions. The factory replaces them with measured
  stage-to-stage rates as soon as there are counts, and publishes no target rate before that.
- **One definition each.** The SQL for stages 3 to 8 lives in one file, reviewed once. A report never recomputes a
  stage its own way.

## 3. How it works

```mermaid
flowchart LR
  S[Signals] -->|briefs| Q[(Queue: gtm issues)]
  M[Metrics] -->|weakest stage| Q
  Q --> A[Asset]
  Q --> F[Friction]
  A --> V{Verifier}
  F --> V
  V -->|pull request| P((Founder merges))
  P --> D[Distribution prep]
  D -->|drafts| O((Founder posts))
  O --> R[Reach and visits]
  R --> T[Trials] --> C[Paid]
  T --> K[Trial desk] -->|briefs| O2((Founder writes))
  R --> M
  T --> M
  C --> M
  H[Desk] -.->|checks| A
  H -.->|checks| M
```

**The queue** is the GitHub issues labelled `gtm`. An issue is ready when it has an owner line, acceptance criteria and
no open blocker. The founder steers the factory by ordering issues, not by prompting.

**A station** is a skill file in this repository (`.claude/skills/gtm-<station>/SKILL.md`) plus a scheduled task that
starts a fresh cloud session with that skill. It takes the top ready issue for its station, does the work on a branch,
and ends with a pull request or a draft. It never merges and never publishes.

| Station | Runs | Takes | Produces | The founder's part |
|---|---|---|---|---|
| **Signals** | Weekly | Search queries (once Search Console is registered); public threads and job postings where a team shows the pain; the vendor pages our comparison pages cite | Briefs for the queue. A shortlist of threads and companies sorted KEEP, HOLD or DQ, each with a link to the signal and one line of why, and never one already listed. For each cited vendor page that changed: what changed and one content angle. "Nothing new" is one line | Order the queue; choose whom to talk to |
| **Asset** | Twice a week | The top content issue (#160, #165 to #168, #118, #117, #170) | One pull request: a page, guide, tutorial or README, with a table of every claim and its dated source | Approve claims, merge |
| **Verifier** | Inside every Asset and Friction run, as a separate agent | The diff | Pass or fail: each claim checked against its source, `script/docs-check`, the website build, tests, link and layout checks | None unless it fails |
| **Friction** | Weekly | The weakest funnel step of the last report, and what trial briefs say | One pull request that removes a step between landing page and first job | Merge |
| **Distribution prep** | Weekly | Assets merged that week | Drafts per channel (#164, #169, #170, #171, #172) in one checklist issue | Edit, post, tick |
| **Metrics** | Monday, before the review (#174) | The collectors of section 5 | One ledger line and the weekly report as a comment on #174 | Read it |
| **Trial desk** | Daily, from F3, once there are trials to report | New sign-ups, trials, connected servers, stalled trials | A brief per organization: stage reached, days left, SDK if known. Facts only | Decide whether to write, and write it |
| **Inbox** | Twice a day, from F3, if decision 8 allows it | Mail to the support and sales addresses | Each mail ranked P0 to P4, a reply left in the mailbox's Drafts with every unverified claim marked, a line in the feedback log. P0 is raised at once | Edit and send every reply |
| **Desk** | In the Monday session at first; every weekday from F3 | Every other station's output, the run ledger and the scheduled tasks' last runs | One list for the founder: what to merge, what to post, who wrote, what failed. A push notification on a failure | Work the list. A day with no list is itself the alarm |

**What every station reads.** A station starts with no memory, so what it must know is written down once, in the
repository, and corrected there:

| File | Holds | Kept true by |
|---|---|---|
| Fact sheet | Prices, limits, the SDK list, what is MIT and what is licensed, the benchmark figures with their conditions | Generated from `catalog/pricing.json` and the benchmarks page; a test fails when it drifts |
| Intake | The founder's answers, given once: who the product is for (size, stage, stack), who feels the pain and who signs, which signals count, which accounts are off limits, what makes a mail P0 | The founder; reviewed monthly |
| Voice guide | How the founder writes, from the founder's own posts and mails | The founder's edits to drafts |
| Covered list | Threads and companies already put in front of the founder | Signals |
| Feedback log | What trial users and customers asked for or tripped over, one line each | Inbox and Trial desk |

A correction the founder makes twice becomes a line in the station's skill file: the second time is the sign that a
rule is missing.

## 4. Channels

Each channel is supplied by a station, published by the founder, and judged by one stage count. A channel that has had
four weeks of supply and shows no stage 3 or stage 4 count attributed to it stops getting assets until the monthly
review says otherwise.

| Channel | What feeds it | Issues | Who publishes | Judged by |
|---|---|---|---|---|
| Search: comparison, migration and solution pages, docs, error-code pages | Asset | #165 to #168, #118 | Merge deploys it | Search clicks; visits and sign-ups by landing page |
| GitHub and package registries: README, SDK pages, topics | Asset | #155, #126 | Merge, and registry releases | Referrers, clones, downloads |
| AI assistants: `llms.txt`, docs that read well as plain text | Asset | #117 | Merge deploys it | Self-reported source at sign-up |
| Technical launch: essay, Show HN, Lobsters, Crystal forum | Asset drafts the outline and samples | #161 to #164 | Founder only | The launch week's cohort through stage 7 |
| Language communities: one cross-language tutorial a week | Asset, Distribution prep | #170 | Founder | Sign-ups by tagged link |
| Newsletters | Distribution prep | #171 | Founder sends each pitch | Sign-ups by tagged link |
| Build in public | Distribution prep, from commits and releases | #172 | Founder | Visits by tagged link |
| Founder conversations and founding customers | The Signals shortlist and Trial desk briefs: the signal and the facts, not the message | #173, #80 | Founder only. No generated messages, no scraping, no bulk sending | Stage 4 to stage 7 for those organizations |
| Try before install: the demo console and a one-command start | Friction | #149 to #151, #158 | Merge deploys it | Stage 2 to stage 4 rate |

**Attribution without tracking people.** Three additions, each a small portal or site change that needs the owner's
approval and a line in the Privacy Policy before it ships:

1. Links in posts carry a plain tag (`?ref=hn-launch`). The site counts page loads by tag and stores nothing about the visitor.
2. The site passes the tag and the landing page into the sign-up link, and the portal stores them on the organization.
3. The sign-up form asks one optional question: "How did you hear about JoobQ?" For developer tools this answer is
   usually more reliable than any tag.

## 5. Monitoring and review

**What is kept**

| Record | Where | Written by | Purpose |
|---|---|---|---|
| Funnel ledger | `metrics/weekly.jsonl` on a `gtm-data` branch: one line per ISO week with every stage count and its source | Metrics | The one source for every report and chart. Never edited by hand |
| Run ledger | `runs.jsonl` on the same branch: station, issue, start, result, pull request, checks | Every station | Reliability and cost |
| Weekly report | One comment on #174 | Metrics | The Monday review |
| Experiments | Issues labelled `gtm:experiment`: hypothesis, stage, metric, start and end date, decision | Founder, Signals | What was tried and what was learned |
| Dashboard | A private page that draws the funnel ledger: stage counts, week-over-week, channel scorecard, open experiments | Built once in F4 | Reading the trend without opening files |

A separate branch for the ledgers keeps data commits off `master`, so they trigger no deploy and need no review
(to confirm: branch protection allows a workflow to push to `gtm-data`).

**What collects the numbers**

| Data | How | Access it needs | Cost |
|---|---|---|---|
| Stages 3 to 8 | A weekly GitHub workflow runs the aggregate SQL and writes the counts. `portal-backup.yml` already reaches the portal database on a schedule through the `PORTAL_DATABASE_URL` secret; this one follows it | That secret, or better a read-only database role made for it. No agent session gets database access: the workflow hands over counts | Free |
| Stages 1 and 2 | Site analytics, the open decision of #159. The option with no third party is a small counting endpoint on the portal: no cookie, no address stored | A decision, then a Privacy Policy and subprocessor update if a third party is involved | Free |
| Stage 0 | Search Console and Bing Webmaster | The owner verifies the domain and submits both sitemaps | Free |
| GitHub clones, views, referrers | A weekly workflow stores them: GitHub keeps only 14 days | A token that may read repository traffic (to confirm which) | Free |
| Registry downloads | The public download APIs of PyPI, npm, RubyGems, crates.io and Packagist | An outbound network allowance for those hosts | Free |
| Image pulls | The GHCR package page (to confirm whether an API gives the count) | To confirm | Free |

**Alerts.** A push notification for: a first server connected by a new organization, a verified checkout, a station
run that failed, a week in which a scheduled task did not fire. Portal uptime is already watched (`portal-uptime.yml`).

**Review rhythm**

- **Monday, 30 minutes (#174).** Read the report: stage counts, the two weakest steps, what shipped, what is waiting to
  be posted. Order the queue. Start or end at most one experiment.
- **Monthly.** The channel scorecard: supply, stage counts, keep or stop. Compare measured rates with the master plan's
  table and correct the plan.
- **Quarterly.** Whether the price, the trial and the free tier still fit what the funnel shows.

## 6. Reliability, safety and cost

**Reliability**

- **One writer per artifact.** A station works on the branch `gtm/<station>/<issue>` and skips an issue that already
  has an open pull request. A run can be repeated with no harm.
- **Labels are the state.** `gtm:ready`, `gtm:in-progress`, `gtm:review`, `gtm:to-send`, `gtm:sent`. An issue stuck in
  `gtm:in-progress` for more than a day is a failed run, and the Desk says so.
- **Nothing reaches the site unchecked.** The Verifier runs the same steps as the Website and Docs workflows before a
  pull request opens, because neither workflow runs on pull requests today.
- **Undo is a revert.** Every output is a commit on `master` through a pull request; reverting it redeploys the site.
- **Created paused, started one at a time.** A scheduled task is created disabled. One station is switched on, watched
  for two clean weeks, and only then the next.
- **A pull request shows the page.** The Verifier attaches a screenshot of every page a pull request changes, at phone
  and desktop width.

**Safety**

- **A person speaks for JoobQ.** No station posts, comments in a community, sends mail or messages anyone. This is the
  guardrail of #143, #163 and #173, and it is also what keeps a new account from being banned.
- **Claims are approved, not generated.** Every statement about another product has a dated link to that vendor's own
  page and waits for the founder (#165, #167). Prices come from `catalog/pricing.json`, numbers from the benchmarks page.
- **Aggregates only.** Stations see counts. Account data stays in the portal.
- **What a station reads on the web is data.** A page that tells an agent to do something is ignored, and a station
  that researches cannot publish: its output is an issue.
- **Least access, widened by delivered work.** Each scheduled task gets only the connectors its station needs. A
  station earns the next one (a mailbox's Drafts, for example) by clean runs, never on the first day.

**Cost**

- **No tool spend.** GitHub, Render's static hosting, Search Console and the registries are free. Nothing here needs a
  paid marketing tool or an advertisement.
- **Claude usage is the cost that can grow.** Start at six runs a week (Signals 1, Asset 2, Friction 1, Distribution
  prep 1, Metrics with the Desk 1). The Trial desk adds a short daily run from F3. Metrics, Distribution prep
  and the Trial desk are routine and can run on a smaller model.
- **A work-in-progress limit.** When three factory pull requests are open and unmerged, Asset and Friction skip their
  run. The factory never outruns the founder's review time, which is the real bottleneck.
- **The founder's time:** about two to three hours a week: the Monday review, merging, and posting.

## 7. Build order

Each phase ends when its exit line is true, not on a date. The dates of #143 stay the plan's dates.

| Phase | What is built | Exit |
|---|---|---|
| **F0. Decisions** | #148 settled; the analytics choice of #159; this plan approved or changed; the intake answered; the labels; Search Console registered | The decisions are written in the issues |
| **F1. Measurement** | The stage SQL and the weekly funnel workflow; the ledgers on `gtm-data`; the Metrics station; site events; the GitHub and registry collectors | One weekly report on #174 with real counts for stages 3 to 8, and for 1 and 2 as soon as analytics is live |
| **F2. Production line** | The fact sheet and the voice guide; the Asset, Verifier, Friction and Distribution prep skills and their scheduled tasks; the work-in-progress limit; the Desk inside the Monday session | Two assets merged from factory pull requests with no failed check after merge, and their drafts delivered |
| **F3. Acquisition loop** | The Trial desk; the Signals shortlist; the Inbox and the weekday Desk, if decided; the tag, landing page and "how did you hear" attribution; the founding-customer offer of #80 in use | Every new organization of a week has a known source and a known last stage |
| **F4. Optimise** | The dashboard; the monthly scorecard; the first keep-or-stop decisions; a review of what may merge without the founder | A channel has been stopped or doubled on the evidence of the ledger |

F1 comes before F2 on purpose: an asset shipped before stage counts exist cannot be judged.

## 8. Decisions for the founder

1. **Analytics (#159):** a first-party counting endpoint on the portal, a hosted privacy-friendly tool, or host logs.
2. **The weekly funnel workflow** may use `PORTAL_DATABASE_URL` to run aggregate, read-only SQL.
3. **Attribution:** storing a tag and landing page on the organization, and the optional question at sign-up.
4. **The run budget and the limit:** six runs a week and three open pull requests, or other numbers.
5. **Where ledgers live:** a `gtm-data` branch, or somewhere else.
6. **Merging:** every factory pull request waits for the founder. Revisit in F4, never for pages with claims about other products.
7. **First messages (#173):** keep "no generated messages", so Signals hands over the signal and the founder writes;
   or allow a first touch drafted into the founder's Drafts, rewritten and sent by hand, a few a week. Sequences of
   follow-ups to people who did not answer are not proposed either way.
8. **The Inbox station:** whether an agent may read the support and sales mailbox to rank mail and leave draft replies.

Decided 2026-11-28: decision 1 is a first-party counting endpoint on the portal, and decision 2 is yes.

## 9. Risks

| Risk | What limits it |
|---|---|
| The founder is the bottleneck and work piles up unread | The work-in-progress limit; drafts arrive ready to post |
| The audience is too small for any funnel to matter | Reach is measured from week one; founder conversations (#173) do not wait for traffic |
| Show HN is used once, before the trial path is smooth | It stays behind Phase 1's exit, and behind a stranger's timed run (#78) |
| Trying it on a laptop needs a public https address, so the first run needs a tunnel | The first Friction candidate, with the decision of #158 |
| A wrong claim about another product is published | Dated sources, the Verifier, the founder's approval, legal review (#61) |
| Usage grows without results | The run ledger, the weekly budget, the monthly keep-or-stop |
| Nine languages have no free way to run a server, so few visitors start | Measured as the stage 2 to stage 4 rate; the quarterly review decides on the evidence |

## 10. Where these practices come from

Two guides by xAI were read on 2026-11-28 for how others staff this work with agents:
[Grok Bot for Marketing](https://x.ai/bot/guides/grok-bot-for-marketing) (24 September 2026) and
[Grok Bot for Founder-Led Sales](https://x.ai/bot/guides/grok-bot-for-founder-led-sales) (6 October 2026).

**Taken from them**

- One job per agent, and a single front door for the founder once the handoffs are real, not before (the Desk).
- Everything is created paused; permissions start small and grow with delivered work.
- A signal with a link beats a job title; KEEP, HOLD and DQ with one line of why; never resurface what was covered.
- Mail is ranked, answered in Drafts with unverified claims marked, and logged; a recurring theme becomes an issue.
- A watch on other vendors that reports what changed and one content angle, and contacts nobody.
- A correction given twice becomes a saved rule. An analyst recommends; a person decides what goes live.
- An intake, answered once, before any routine runs.

**Not taken**

- **Staged cold sequences** (a daily batch, follow-ups for about eight touches). #173 rules them out, and a product
  sold to engineers on plain claims is not helped by them.
- **Enriching the people who star or fork the repository** and writing to them. GitHub's acceptable use policy forbids
  using its data for unsolicited mail, the Privacy Policy says we send no marketing email, and there are 36 of them.
- **Paid advertising** and anything that needs an advertising account: the budget is zero.
- **Scanning X as the main source.** The stations have no access to it; public threads are found through search.
