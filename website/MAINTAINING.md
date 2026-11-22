# Maintaining the website

Astro 7 + Tailwind CSS 4, fully static, plus the VitePress docs site at `/docs`. Node 22, pnpm (website) and npm (docs).

```bash
cd website
pnpm install
pnpm dev       # http://localhost:4321
pnpm build     # astro check + static build into dist/, then the docs site into dist/docs
pnpm check:links  # after a build: every internal link and #anchor of dist/ resolves
pnpm test      # node specs: pricing facts, grid, copy, legal prices (CI runs them, and `node --test script/*.test.mjs` from the root)
pnpm check:pricing # after a build, needs Playwright: the cards of /pricing at 360-1440 px, light and dark (REQUIRE_PLAYWRIGHT=1 fails without it); not in CI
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
  `/docs/self-hosted/*`, `/docs/reference/sdk-installation`; the portal pages `/docs/control-plane/*`, which are not
  published, go to the licence page) to its page in the new site,
  else `/docs/`. Keep the keys: links to them exist. When a page of `docs/site` moves, add its old path here; a target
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

| What | File |
| --- | --- |
| Prices, limits, Stripe lookup keys | `../catalog/pricing.json` only, then `node script/catalog.mjs generate` from the repository root: it rewrites the generated copies (website, console) and every price marker in the docs and OPERATIONS.md; `check` (CI, `script/docs-check`) fails on a stale copy or a price typed anywhere else. A price in prose is `<!--price:pro.monthly-->$79<!--/price-->`, in a legal page `{{priceProMonthly}}` |
| Pages of the navigation (Features, Languages, Workflows, Console, Comparison, Pricing) | One file each in `src/pages/<slug>.astro`, composed of the section components with `page` (their heading becomes the page's `h1`) and closed by `PageCta.astro`. Titles, meta descriptions and the home page's cards are `src/data/pages.ts`; the nav itself is `nav` in `src/data/site.config.ts`. A new page: the `.astro` file, an entry in `pages.ts`, a nav link (the sitemap follows `pages.ts`) |
| Examples and screenshots on the Features and Languages pages | `src/data/showcase.ts` (copy, which regions and screenshots). The code is read at build time by `src/lib/samples.mjs` from `../examples/quickstart/<language>/` (whole files) and the `region NAME` blocks of `../examples/conformance/<language>/`, the samples the docs use (`../docs/snippets.yml`): never paste code into the site, and a missing region fails the build. Screenshots are the docs' (`../docs/site/public/screenshots`, both themes), through `Shot.astro`, whose glob names the ones bundled |
| Home page | `src/pages/index.astro`: the hero, the guarantees, the three pillars, the cards of `HomeTeasers.astro` (one per page, each keeping the id of the old one-page section, so `/#pricing` still lands) and the FAQ |
| Languages (the list, every "N languages", the Free card's chips) | `src/data/languages.ts`: one entry per language (`native`, `isNew`, `workflows: false` for an SDK that runs jobs only), plus its install tab in `src/data/sdks.ts`. List a language only when its SDK exists, and say so when it is not on its registry yet |
| Card copy and bullets | `src/data/pricing.ts` (amounts and limits come from the catalog through `src/lib/pricing-facts.mjs`; the grid follows the number of plans, `src/lib/pricing-grid.mjs`) |
| Comparison table rows | `src/data/comparison.ts`: append `{ feature, oss, pro, console }` to a group; a cell is `true`, `false`, a short string or `{ text, partial?, note? }` (footnotes in `comparisonNotes`). The first group is the summary shown folded |
| Feature grid and the three pillars | `src/data/features.ts` (icons: add a lucide name to `IconName` and to `ICONS` in `FeatureGrid.astro`) |
| Hero code tabs | `src/data/code-examples.ts`: regions of the conformance workers (`examples/conformance/<lang>/`) and the docs site's Quickstart commands, copied unchanged (dedented), never written for the page |
| SDK install tabs, language tiles and data-flow diagram | `src/data/sdks.ts`: only install methods that work today (registry installs for Python, TypeScript, Ruby, Go and Rust; path copies for Java, PHP and .NET until they are on Maven Central, Packagist and NuGet); the diagram follows `docs/site/evaluate/architecture.md` |
| Console replica (#console) | `src/data/console-preview.ts` (sample data; the pages copy `frontend/pages`), styles in `src/styles/console-replica.css` |
| Saga / signal simulator, the #workflows contrast card | `src/data/workflow-sim.ts` |
| Licence terms and the sovereignty strip under pricing | `src/data/pricing.ts` (`licenceTerms`, `sovereignty`) |
| FAQ | `src/data/faq.ts` |
| Hero copy, nav, footer, links, versions, the Control Plane Login URL (`controlPlaneUrl`) | `src/data/site.config.ts` |

## 3. Toggle or change the release banner

In `src/data/site.config.ts`:

```ts
announcement: {
  enabled: true,                       // false hides it
  text: 'JoobQ Pro v0.3.0 is out.',
  linkLabel: 'Read the notes',
  href: 'https://github.com/azutoolkit/joobq-pro/releases',
},
```

When you cut a release, also bump `versions` there (they are shown in the hero and must match what the docs were checked against).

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

## 5. Theme tokens ("Precision Infrastructure")

Dark first. Every colour is a CSS variable in `src/styles/global.css`: dark values on `:root` (and `.force-dark`),
light values on `:root[data-theme='light']`, mapped to Tailwind names in `@theme inline` (`bg-surface`, `bg-card`,
`text-muted`, `text-accent`, `border-line`, ...). Components never use raw colours. `.force-dark` re-declares the dark
values on an element: the hero workbench, the console frame and the simulator are dark glass in either theme.

| Token | Dark | Use |
| --- | --- | --- |
| `bg` / `surface` / `card` | `#07090e` / `#0d1117` / `#131924` | Canvas, elevated surfaces, interactive cards (`.card`: glass, blur 16px) |
| `line` / `line-strong` | white 8% / 18% | 1px borders, and the hover border; `.card::before` draws the specular top edge |
| `ink` / `muted` / `faint` | `#e8ecf3` / `#a6aebd` / `#8b94a5` | Text |
| `accent`, `accent-2` | `#22d3ee` → `#06b6d4` | JoobQ core, Crystal, the primary action |
| `pro`, `pro-solid`, `pro-2` | `#a5b4fc`, `#818cf8` → `#6366f1` | JoobQ Pro, workflows |
| `ok` / `warn` / `err` | `#34d399` / `#fbbf24` / `#fb7185` (solids `#10b981` / `#f59e0b` / `#f43f5e`) | JoobQUI and healthy / wait_for and compensation / NonRetryableError and dead letters |

- Keep text tokens at 4.5:1 or more against `bg`, `surface` and `card` in both themes (WCAG AA); the light values are
  darker for that reason. Change a colour in both blocks.
- The docs site copies the accent (`--vp-c-brand-*` in `docs/site/.vitepress/theme/style.css`): keep it in step.
- Type: Inter (body, and tight display headings via `.display` / `.h2`), JetBrains Mono for code, versions and metrics.
  Both come from the pinned `@fontsource-variable/*` packages; `BaseLayout.astro` preloads their two latin files.
- Building blocks: `.card` (+ `.card-hover`), `.panel`, `.eyebrow` (+ `-pro`, `-ok`), `.label`, `.pill` +
  `.pill-{ok,warn,err,accent,pro,neutral}` (`.pill-dot` adds the dot), `.kpi`, `.btn-primary`, `.btn-secondary`,
  `.btn-ghost`, `.table-hairline`, `.scroll-x` (horizontal scroller with edge shadows), `.pulse-dot`.
- Atmosphere, decorative only: `.grid-bg` (32px grid faded by a radial mask) behind the hero and `#console`, `.orb`
  (blurred glow, about 15% opacity) behind the workbench, the console frame and the simulator, `.gradient-text` on the
  hero's key nouns. Every animation stops under `prefers-reduced-motion`.
- The theme: an inline script in `BaseLayout.astro` sets `data-theme` before first paint (saved choice in
  `localStorage` key `joobq-theme`, else dark); the navbar button toggles it.
- Code blocks use Shiki's dual themes (`github-light` / `github-dark-default` in the workbench, `github-dark-dimmed` in
  `CodeTabs.astro`) and follow `data-theme` through the `--shiki-*` variables.
- Trust cues (hero bento, guarantees bar) are `trust` and `guarantees` in `src/data/site.config.ts`. Only claims the
  source backs: no certifications, SLAs, customer logos, benchmarks or "tamper-proof" audit, and never "no
  telemetry" (the server checks in with the licence portal every 15 minutes).

## 6. Interactive parts

All vanilla scripts in the components, no framework:

- Tabs: every `[data-tabs]` group (hero workbench, SDK install, console views) uses the script in `BaseLayout.astro`
  (arrow keys, Home, End, `aria-selected`, `hidden`; `data-tabs-sync` moves `data-active` on elements outside the
  tablist, such as the console's callouts, address bar and sidebar).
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
