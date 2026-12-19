# Maintaining the website

Astro 7 + Tailwind CSS 4, fully static, plus the VitePress docs site at `/docs`. Node 22, pnpm (website) and npm (docs).

```bash
cd website
pnpm install
pnpm dev       # http://localhost:4321
pnpm build     # astro check + static build into dist/, then the docs site into dist/docs
pnpm check:links  # after a build: every internal link and #anchor of dist/ resolves
pnpm test      # node specs: pricing copy (free cards, one support card, no plan or portal), grid, the frozen catalog, legal prices (CI runs them, and `node --test script/*.test.mjs` from the root)
pnpm check:pricing # after a build, needs Playwright: the cards of /pricing at 360-1440 px, and its one support card with one mailto link (REQUIRE_PLAYWRIGHT=1 fails without it); not in CI
pnpm check:layout # after a build, needs Playwright: every page and six docs pages at 360-1280 px: no sideways scroll, nothing cut off at the right edge; not in CI
pnpm preview   # serve dist/
```

Copy lives in `src/data/`. Components (`src/components/`) only lay it out.

## 1. Docs: the VitePress site in `docs/site`

`/docs` is the documentation site in `../docs/site` (VitePress; plan and gates in `docs/PLAN.md`), not an Astro route.
`pnpm build` runs `astro check`, `astro build`, then `scripts/build-docs.mjs`, which:

1. in `../docs`: `npm ci`, the generator (`node scripts/generate.mjs`: reference pages and code-sample partials), and
   `vitepress build site` with `DOCS_BASE=<BASE_PATH>docs/` and `DOCS_HOME_URL=<SITE_URL><BASE_PATH>` (the docs nav's
   "joobq.io / Home" link);
2. copies `docs/site/.vitepress/dist` to `dist/docs`;
3. writes redirect stubs (`<meta http-equiv="refresh">`, `<link rel="canonical">` and a plain link): `page/index.html`
   for every `page.html` (VitePress builds `page.html` with `cleanUrls: false`, because Render static sites serve no
   extensionless `page.html`), then one for every old `/docs` URL in `scripts/docs-redirects.json` that the new site
   has no file for.

Any failing step fails the build. `pnpm build:docs` reruns only that script (after an `astro build`).

- **Change a page**: edit `docs/site/**` (Markdown) and check it with `script/docs-check` from the repository root (the
  gates and the VitePress build); `cd docs && npm run dev` serves it alone. The rules (every claim checked against the
  code, samples from the conformance workers, `docs/features.yml` rows, `<ProNote />` on Pro pages) are in `docs/PLAN.md`.
- **Old URLs**: `scripts/docs-redirects.json` maps every URL the earlier `/docs` had (the JoobQ book, the console catalog,
  `/docs/self-hosted/*`, `/docs/reference/sdk-installation`) to its page in the new site, else `/docs/`. The addresses
  of pages that no longer exist go to the nearest page that does: the licence portal's and the licensing pages'
  (`/docs/control-plane/*`, `/docs/licensing/*`, `/docs/operate/licence`) to the quickstart, "Core and Pro"
  (`/docs/evaluate/licensing`) to `/docs/evaluate/`. Keep the keys: links to them exist. When a page of `docs/site` moves, add its old path here; a target
  that does not exist fails the build.
- **Look**: the docs site takes the website's logo (`docs/site/public/joobq-logo.svg`, a copy of `public/favicon.svg`)
  and its accent (`--vp-c-brand-*` in `docs/site/.vitepress/theme/style.css`, the values of `--accent` below). Keep
  them in step when the brand changes. It uses the website's fonts too (Inter and JetBrains Mono from the same pinned
  `@fontsource-variable/*` 5.3.0 packages, imported in `docs/site/.vitepress/theme/index.ts`).
- **Screenshots and diagrams**: the console screenshots in `docs/site/public/screenshots/` come from
  `docs/scripts/screenshots.mjs` (the console in mock mode, see `docs/PLAN.md`); diagrams are ```` ```mermaid ```` fences.
- **Links from the website** to the docs go to built files: `/docs/`, `/docs/quickstart.html`, `/docs/operate/`, ...

`pnpm check:links` (after a build) checks every link of `dist/`, the docs site's too (relative links are resolved
against their page), that every stub points at a real page, and that every old URL is served.

The console has no documentation of its own: its Documentation link opens `https://www.joobq.io/docs/` (this site).

## 2. Update pricing, comparison or features

JoobQ, JoobQ Pro and JoobQUI are free and MIT licensed. The site sells nothing: no plan, no trial, no checkout, and no
link to a licence portal (there is none). `/pricing` shows the free cards and one support card, which names no amount
and links the contact address (`contactUrl` in `src/data/site.config.ts`). Do not promise a response time or a service
level there: nothing in the repository backs one. `tests/pricing-copy.test.mjs` fails on a plan, a trial, a portal link
or a second contact card.

| What | File |
| --- | --- |
| The frozen price catalog | `../catalog/pricing.json` is not a price list any more. It stays, unchanged, only because the legal pages still print its amounts as `{{priceProMonthly}}`-style tokens, filled by `src/legal/legal-config.mjs` from the generated copy (`src/data/catalog.generated.mjs`, written by `node script/catalog.mjs generate`) through `src/lib/pricing-facts.mjs`; the build stops on a token it cannot fill. No page or data file of the site reads it (`tests/pricing-facts.test.mjs`). `node script/catalog.mjs check` (CI, `script/docs-check`) fails on a stale copy, on one of its amounts typed anywhere in the repository, and on a price marker left in a doc. Delete the catalog, the tool, the copy and `pricing-facts.mjs` together once the legal texts quote no price |
| Pages of the navigation (Features, Languages, Workflows, Console, Comparison, Pricing) | One file each in `src/pages/<slug>.astro`, composed of the section components with `page` (their heading becomes the page's `h1`) and closed by `PageCta.astro`. Titles, meta descriptions and the teaser `PageCta` shows are `src/data/pages.ts`. The header shows four links (`nav` in `src/data/site.config.ts`: Docs, Benchmarks, Console, Pricing); the other pages are `navMore` (the phone menu) and the footer's Product column. A new page: the `.astro` file, an entry in `pages.ts`, a nav link (the sitemap follows `pages.ts`) |
| Examples and screenshots on the Features and Languages pages | `src/data/showcase.ts` (copy, which regions and screenshots). The code is read at build time by `src/lib/samples.mjs` from `../examples/quickstart/<language>/` (whole files) and the `region NAME` blocks of `../examples/conformance/<language>/`, the samples the docs use (`../docs/snippets.yml`): never paste code into the site, and a missing region fails the build. Screenshots are the docs' (`../docs/site/public/screenshots`, both themes), through `Shot.astro`, whose glob names the ones bundled |
| Home page | `src/pages/index.astro`, six parts in `src/components/home/` (and `ConsolePreview.astro`): the hero with the saga in every language (`SagaSwitcher.astro`), the measured figures (`NumbersStrip.astro`), the schematic (`Schematic.astro`), the console frame, the edition rows (`HomeEditions.astro`) and pricing with four short answers (`HomePricing.astro`). Its copy and its picks are `src/data/home.ts`, which states no fact of its own: rows come from `comparison.ts`, answers from `faq.ts` (`short`), the cards and the support line from `pricing.ts`. A name it picks that no longer exists fails the build |
| Measured figures (the strip under the hero, the FAQ's "How fast is it?") | `src/data/benchmarks.ts`: cells of `../docs/site/operate/scale/benchmarks.md`. `tests/benchmarks.test.mjs` fails when a figure is not what that page says. Never print a number that page does not have, and never call the results reproducible while it says the harness is unpublished |
| Languages (the list, every "N languages", the Free card's chips) | `src/data/languages.ts`: one entry per language (`native`, `isNew`, `workflows: false` for an SDK that runs jobs only), plus its install tab in `src/data/sdks.ts`. List a language only when its SDK exists, and say so when it is not on its registry yet |
| Card copy and bullets, the support card | `src/data/pricing.ts`: `pricing` (the free cards; the grid follows their number, `src/lib/pricing-grid.mjs`) and `support` (one card: `href: 'contact'` is the contact address). No amount is typed there |
| Comparison table rows | `src/data/comparison.ts`: append `{ feature, oss, pro, console }` to a group; a cell is `true`, `false`, a short string or `{ text, partial?, note? }` (footnotes in `comparisonNotes`). The first group is the summary shown folded |
| Feature grids (Features, Workflows) | `src/data/features.ts`: text cells (edition, title, body), no icons |
| Hero code tabs | `src/components/home/SagaSwitcher.astro`: the `wf-saga` region of every conformance worker and, for Crystal, the workflow of `../src/workflows/demo/order_fulfilment.cr` (`block` in `src/lib/samples.mjs`), read at build time. The panels are stacked in one grid cell (`data-tabs-stack`), so changing language never changes the frame's size |
| SDK install tabs, language tiles and data-flow diagram | `src/data/sdks.ts`: only install methods that work today (registry installs for Python, TypeScript, Ruby, Go and Rust; path copies for Java, PHP and .NET until they are on Maven Central, Packagist and NuGet); the diagram follows `docs/site/evaluate/architecture.md` |
| Console replica (#console) | `src/data/console-preview.ts` (sample data; the pages copy `frontend/pages`), styles in `src/styles/console-replica.css` |
| Saga / signal simulator, the #workflows contrast card | `src/data/workflow-sim.ts` |
| The sovereignty strip under pricing, the brief at `/enterprise-ready` | `src/data/pricing.ts` (`sovereignty`), `src/data/enterprise-ready.ts` |
| FAQ | `src/data/faq.ts` |
| Hero copy, nav, footer, links, versions, the contact address (`contactUrl`) | `src/data/site.config.ts` |

## 3. Toggle or change the release banner

In `src/data/site.config.ts`:

```ts
announcement: {
  enabled: true,                       // false hides it
  text: 'JoobQ SDKs updated to {sdk}.',
  linkLabel: 'Read the notes',
  href: 'https://github.com/azutoolkit/joobq/releases',
},
```

Never type a version in the banner: `{sdk}` is the `version:` of `../shard.yml` and `{core}` the joobq release in
`../shard.lock`, both read at build time (`src/lib/versions.mjs`; `tests/versions.test.mjs` and `scripts/check-banner.mjs`
fail on a typed one). JoobQ Pro is part of the joobq shard and has no version of its own.

## 4. Build and deploy

The output is plain files in `dist/`. Two environment variables control URLs at build time:

| Variable | Default | Use |
| --- | --- | --- |
| `SITE_URL` | `https://www.joobq.io` | Canonical origin |
| `BASE_PATH` | `/` | Sub-path the site is served from |

- **Render** (the live host): the `joobq-website` static site in `render.yaml` at the repository root. Render rebuilds
  and deploys on every push that changes a path of its `buildFilter`: `website/**` and what the docs generator reads
  (`docs/**`, `examples/conformance/**`, `spec/golden/openapi.json`, `src/**`, ...); set `SITE_URL` in its environment once. `.github/workflows/website.yml`
  only checks that the site builds. See `OPERATIONS.md`, "Deploying to Render".
- **Cloudflare Pages**: root directory `website`, build command `pnpm install && pnpm build`, output `dist`,
  environment `NODE_VERSION=22`, `SITE_URL=https://<your domain>`.
- **Netlify**: base directory `website`, build command `pnpm build`, publish directory `website/dist`,
  `NODE_VERSION=22`, `SITE_URL=https://<your domain>`.

In components use `url()` from `src/lib/url.ts`, which adds `BASE_PATH`; the docs site gets it through `DOCS_BASE`.

## 5. Theme tokens ("Matte Graphite")

One dark theme, flat on purpose. Every colour is a CSS variable in `src/styles/global.css`, mapped to Tailwind names in
`@theme inline` (`bg-surface`, `bg-raised`, `text-muted`, `text-accent`, `border-line`, ...). Components never use raw
colours. The same values are the dark theme of the console (`../frontend/assets/css/main.css`) and of the docs
(`../docs/site/.vitepress/theme/style.css`): change a value in all of them.

| Token | Value | Use |
| --- | --- | --- |
| `bg` / `surface` / `raised` | `#0b0c0e` / `#121417` / `#171a1e` | Canvas, panels, the hover and selected step |
| `line` / `line-strong` | `#22252a` / `#3f444c` | 1px borders and dividers; a control's or a hovered card's border |
| `ink` / `muted` | `#f4f4f5` / `#8e95a2` | Text. There is no third text level: nothing dimmer passes 4.5:1 |
| `accent` (`accent-hover`, `accent-ink`) | `#ea580c` (`#f97316`, `#0b0c0e`) | The brand: the primary button, the selected tab's rule, a section's number. Text on it is dark |
| `ok` / `warn` / `err` / `run` | `#22c55e` / `#f59e0b` / `#f87171` / `#60a5fa` | State: done, waiting or compensating, failed, running. State never borrows the accent |

- `tests/design-guardrails.test.mjs` fails the build on a gradient, a blur or backdrop filter, a shadow, a pill radius
  (`rounded-full`, `9999px`), a second theme (`data-theme`, `prefers-color-scheme`) or window-chrome dots anywhere in
  `src/`. Depth is a border and a surface step. The console replica may keep round switch thumbs and dots, as the
  product has them.
- Radii: `--radius-control` 6px (buttons, inputs, chips), `--radius-panel` 8px (panels, code frames). Spacing on an 8px
  scale: `.section` is 96px above and below with a rule on top, cells use 24 or 32px.
- Layout: one 1200px column. `.rails` (BaseLayout) draws a 1px rail on each side from under the header to the end of
  the footer; `.container-x` is the padded column inside it. Sections are left-aligned; nothing is centred for effect.
- Type: Inter at weight 600 with `-0.03em` for `.display` / `.h2`, JetBrains Mono for code, versions, figures and the
  small uppercase labels (`.eyebrow`, `.label`; `<b>` inside an eyebrow is the section's number, in the accent).
  `.num` sets tabular figures: use it on every metric and price. Both fonts come from the pinned
  `@fontsource-variable/*` packages; `BaseLayout.astro` preloads their two latin files.
- Building blocks: `.panel` and `.card` (the same solid surface; `.card-hover` strengthens the border), `.pill` (a
  mono tag in a hairline box, `.pill-{ok,warn,err}` colour its text, `.pill-dot` adds a square marker), `.marker`,
  `.kpi`, `.btn-primary`, `.btn-secondary`, `.btn-ghost`, `.link-mono`, `.table-hairline`, `.scroll-x`.
- Motion: colour transitions of 150 ms and nothing else. Nothing pulses, pings, counts up or slides; a spinner turns
  only while something is loading or running. The same rule holds in the console (`../frontend/README.md`).
  Under `prefers-reduced-motion: reduce` there is no transition and no animation at all, on the site and in the docs
  theme (`global.css`, `docs/site/.vitepress/theme/style.css`); a guard test checks both blocks are there.
- Focus: the global `:focus-visible` ring (2px accent) is the only focus style. Never add `focus:outline-none`; a field
  may drop its own outline only when its wrapper draws the ring with `:focus-within`.
- Narrow screens: no page scrolls sideways at 360 px, and nothing is cut off at the right edge. A grid that holds a
  wide table needs `grid-cols-1` (a track that may shrink) and the table a scrolling wrapper; a long identifier in
  running text needs `[overflow-wrap:anywhere]`. `pnpm check:layout` checks every page, the docs nav bar included
  (its links sit behind the menu button below 1280 px, where they do not fit).
- No icon tiles: a list of features is text cells in one bordered grid (`FeatureGrid.astro`), numbered in mono where
  the order means something. Icons stay only where they are a control (the menu, the copy state, print).
- Code blocks use one Shiki theme, `vesper` (the components pass it), on `--code-bg`.
- The mark is `public/favicon.svg`; the console (`../frontend/components/common/JoobQBrandMark.vue`), the docs
  (`../docs/site/public/joobq-logo.svg`) and `public/og.png` (`node scripts/og-image.mjs`) draw the same one.
- Trust cues are `guarantees` in `src/data/site.config.ts` (the Features page). Only claims the source backs: no
  certifications, SLAs, customer logos or "tamper-proof" audit, no figure that `src/data/benchmarks.ts` does not hold,
  and for what leaves the network, the sentence the code backs: "the server makes no call to JoobQ" (it has no licence
  client). Do not widen it to "no outbound traffic": the server calls what an admin configures (the identity provider,
  alert channels, a SIEM).

## 6. Interactive parts

All vanilla scripts in the components, no framework:

- Tabs: every `[data-tabs]` group (the hero's languages, SDK install, console views) uses the script in
  `BaseLayout.astro` (arrow keys, Home, End, `aria-selected`, `hidden`; `data-tabs-sync` moves `data-active` on
  elements outside the tablist, such as the console's callouts, address and sidebar). A group with `data-tabs-stack`
  keeps every panel laid out and marks the others `inert` instead of `hidden`, so it never changes size.
- `SagaSimulator.astro` (data in `src/data/workflow-sim.ts`) replays the conformance workflows on timers (no
  randomness); it appears in `#workflows` and in the console's workflow view. Calls an operator makes (the signal, a
  re-drive, the console's dead-letter re-drive) go through `src/lib/audit-feed.ts`, which appends the row to every
  `<tbody data-audit-feed>` on the page, with the real action names (`dlq.redrive`, `METHOD /path`).

## 7. Legal pages

The legal documents (Terms, Privacy, Licence, Cookies, Acceptable Use, DMCA, DPA) are Markdown in `src/legal/`, listed in
`src/legal/docs.json` (slug, title, order, whether the footer links them) and rendered at `/<slug>` by `src/pages/[doc].astro`
through `LegalLayout.astro` (table of contents from the `##` headings, last-updated badge, cross-navigation, print styles).

- The company's facts live in `src/legal/legal-config.mjs` (`legalConfig`): name, emails, address, governing state, dates. Write
  them in the Markdown as `{{companyName}}`, `{{privacyEmail}}` and so on (an unknown token fails the build). A value not known
  yet is a `[PLACEHOLDER: ...]` string.
- `reviewed: false` shows the "Draft, pending legal review" banner and a `noindex` tag on every page; it is `true` since
  2026-11-20 (owner's approval, see `LEGAL_REVIEW.md`). While it is `true`, `pnpm check:legal` fails if any `[PLACEHOLDER]`,
  `[OWNER: ...]` or `[COUNSEL: ...]` blank remains or the banner is shown.
- `pnpm build` runs `scripts/check-legal.mjs` after `astro build` (titles, canonical URLs, navigation, sitemap.xml, robots.txt,
  footer links, banner and placeholders). Run `pnpm check:legal` for the strict version.
- The documents are templates written for counsel's review, not legal advice.
- `LEGAL_REVIEW.md` is the checklist for counsel: what must be done before publishing, every `[PLACEHOLDER]` by document, the files this work touched and the open owner decisions. Regenerate its placeholder list after a text changes (`pnpm check:legal` prints the distinct ones).
