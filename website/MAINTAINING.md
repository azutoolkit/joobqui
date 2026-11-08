# Maintaining the website

Astro 7 + Tailwind CSS 4, fully static, plus the VitePress docs site at `/docs`. Node 22, pnpm (website) and npm (docs).

```bash
cd website
pnpm install
pnpm dev       # http://localhost:4321
pnpm build     # astro check + static build into dist/, then the docs site into dist/docs
pnpm check:links  # after a build: every internal link and #anchor of dist/ resolves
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

The console's in-app documentation catalog (`frontend/utils/documentationCatalog.ts`, from `docs/*.md`) is separate and
no longer read by the website.

## 2. Update pricing, comparison or features

| What | File |
| --- | --- |
| Pricing tiers, prices, card bullets | `src/data/pricing.ts` (set `placeholder: false` once a price is real) |
| Comparison table rows | `src/data/comparison.ts`: append `{ feature, oss, pro, console }` to a group; a cell is `true`, `false` or a short string |
| Feature grid and the three pillars | `src/data/features.ts` (icons: add a lucide name to `IconName` and to `ICONS` in `FeatureGrid.astro`) |
| Hero code tabs | `src/data/code-examples.ts`: regions of the conformance workers (`examples/conformance/<lang>/`) and the docs site's Quickstart commands, copied unchanged (dedented), never written for the page |
| SDK install tabs (landing page) | `src/data/sdks.ts`: only install methods that work today (path dependencies for the 8 SDKs, none is on a registry) |
| Console mock-ups | `src/data/console-preview.ts` |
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
| `SITE_URL` | `https://joobq.io` | Canonical origin |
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

## 5. Theme tokens

The look follows the JoobQUI control-plane console. Every colour is a CSS variable in `src/styles/global.css`:
dark values on `:root`, light values on `:root[data-theme='light']`, mapped to Tailwind names in `@theme inline`
(`bg-surface`, `text-muted`, `text-accent`, `border-line`, ...). Components never use raw colours.

| Token | Dark | Light | Use |
| --- | --- | --- | --- |
| `bg` / `surface` / `surface-2` | `#0f151d` / `#11161f` / `#0c1118` | `#f6f7f9` / `#ffffff` / `#eef0f3` | Page, cards, banded sections |
| `line` | `#202731` | `#dfe3e8` | 1px borders |
| `ink` / `muted` / `faint` | `#e8ebf1` / `#a0a6b0` / `#8a919c` | `#171717` / `#4c505a` / `#5d626c` | Text |
| `accent` | `#19cec6` | `#006d6d` | The only accent: links, eyebrows, primary button |
| `ok` / `warn` / `err` | `#8fc990` / `#c7b77c` / `#fb9890` | `#064b34` / `#7d6700` / `#c01d27` | Status pills only |
| `pro` | `#a78bfa` | `#7c3aed` | Small marker for JoobQ Pro, nothing else |

- To change the accent, set `--accent`, `--accent-hover`, `--accent-ink` (text on the accent) and `--accent-tint`
  in both blocks. Keep text tokens at 4.5:1 or more against `bg`, `surface` and `surface-2` (WCAG AA); the light
  accent is darker than the console's `#007c7c` for that reason.
- Building blocks: `.panel`, `.eyebrow`, `.label`, `.pill` + `.pill-{ok,warn,err,accent,pro,neutral}` (`.pill-dot`
  adds the dot), `.kpi`, `.icon-tile`, `.btn-primary`, `.btn-secondary`, `.table-hairline`. No glows, gradient text
  or shadows beyond the panel hairline.
- The theme: an inline script in `BaseLayout.astro` sets `data-theme` before first paint (saved choice in
  `localStorage` key `joobq-theme`, else the system setting, else dark); the navbar button toggles it.
- Code blocks use Shiki's dual themes (`github-light` / `github-dark-dimmed`, set in `CodeTabs.astro`)
  and follow `data-theme` through the `--shiki-*` variables.
- Trust cues (hero, console mock-up) are `trust` in `src/data/site.config.ts`. Only claims the source backs: no
  certifications, SLAs, customer logos or "tamper-proof" audit.
