# Maintaining the website

Astro 5 + Tailwind CSS 4, fully static. Node 22 and pnpm.

```bash
cd website
pnpm install
pnpm dev       # http://localhost:4321
pnpm build     # astro check + static build into dist/
pnpm preview   # serve dist/
```

Copy lives in `src/data/`; the docs come from the console (below). Components (`src/components/`) only lay it out.

## 1. Docs: the self-hosted console's documentation, built in

There are no Markdown files to edit here. `/docs` is the self-hosted console's documentation catalog,
`frontend/utils/documentationCatalog.ts` (shown in the console by `components/common/DocumentationPortal.vue`),
read at build time, so the website and the console cannot drift. Edit a page in the catalog and rebuild (restart
`pnpm dev`: the catalog is read when the content layer loads). `pnpm dev`, `pnpm check` and `pnpm build` first run
`scripts/sync-catalog.mjs`, which copies `documentationCatalog.ts` and `documentation.ts` into `src/generated/`
(git-ignored); the website imports those copies, never files under `frontend/`, because compiling a file there makes
Vite read `frontend/tsconfig.json`, which needs Nuxt's generated `.nuxt/` and so fails in a clean checkout.

| What | Where |
| --- | --- |
| Which entries are published, and their URLs | `src/lib/catalog.ts`. Left out: the console's "Creator Architecture" section (quadrant `runbooks`: monorepo and local development, SaaS control-plane and tenant operations, the operations agent internals, the licensing engine) and any entry whose only role is `creator` ("Creator / Platform"). URLs: the catalog id below `/docs` (`/docs/how-to/connect-your-environment`), a section's `README.md` at the section (`/docs/how-to`), the top `README.md` at `/docs` |
| GitBook syntax | `src/lib/gitbook.ts` turns `{% hint %}`, `{% tabs %}` / `{% tab %}`, `{% stepper %}` / `{% step %}`, `{% code title lineNumbers %}`, `<table data-view="cards">` (with the console's `parseCardsTable`) and `<details>` into HTML; the styles are the `.doc-*` rules in `src/styles/global.css`. Fenced ` ```mermaid ` blocks become diagrams in the browser (see "Mermaid" below). Language tab groups (two or more tabs named Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET) follow one choice per page, saved in `localStorage` key `joobq-docs-language` (`src/components/DocsLanguageTabs.astro`) |
| Links between pages | Written as in GitBook (`../how-to/x.md#anchor`), resolved with the console's `resolveRelativeDocLink`. A link to a left-out page becomes plain text, and a table row or list item that only links to left-out pages is dropped |
| The collection | `src/content.config.ts`: a content loader over `websiteDocs`; Astro's Markdown pipeline (`astro.config.mjs`) renders each page |
| Sidebar sections | `docsSections` in `src/data/site.config.ts` (the catalog's quadrants); pages follow the catalog's order |
| Pages of the website's own | `src/pages/docs/...` plus an entry in `extraDocs` (`src/lib/docs.ts`), e.g. `reference/sdk-installation` (from `src/data/sdks.ts`) |
| Old URLs | `redirects` in `astro.config.mjs` sends the hand-written pages' URLs to their catalog pages |

Every API, flag and variable a page names must exist in the source (`src/` of joobq, joobq-pro, joobqui): check
the catalog entry before publishing it.

Render (`render.yaml`, service `joobq-website`) rebuilds on changes under `website/**` only; a change to the catalog
alone does not redeploy the site until the build filter also lists `frontend/utils/documentation*.ts`.

### Mermaid

` ```mermaid ` blocks are rendered in the browser by `mermaid` (exact version in `package.json`), loaded with a
dynamic `import()` only on pages that have a diagram (`src/components/MermaidDiagrams.astro`, included by the docs
layout). The diagram colours are read from the theme tokens and the diagrams are drawn again when the theme is
toggled. Until the script runs (or without JavaScript) the source is shown.

## 2. Update pricing, comparison or features

| What | File |
| --- | --- |
| Pricing tiers, prices, card bullets | `src/data/pricing.ts` (set `placeholder: false` once a price is real) |
| Comparison table rows | `src/data/comparison.ts`: append `{ feature, oss, pro, console }` to a group; a cell is `true`, `false` or a short string |
| Feature grid and the three pillars | `src/data/features.ts` (icons: add a lucide name to `IconName` and to `ICONS` in `FeatureGrid.astro`) |
| Hero code tabs | `src/data/code-examples.ts` |
| SDK install tabs (landing page and `/docs/reference/sdk-installation`) | `src/data/sdks.ts`: the registry packages published by `.github/workflows/sdk-release.yml` (names in `templates/sdks/<lang>/`); copying `sdks/<lang>` is the fallback in the note |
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
| `SITE_URL` | `https://joobq-website.onrender.com` | Canonical origin |
| `BASE_PATH` | `/` | Sub-path the site is served from |

- **Render** (the live host): the `joobq-website` static site in `render.yaml` at the repository root. Render rebuilds
  and deploys on every push that changes `website/`; set `SITE_URL` in its environment once. `.github/workflows/website.yml`
  only checks that the site builds. See `OPERATIONS.md`, "Deploying to Render".
- **Cloudflare Pages**: root directory `website`, build command `pnpm install && pnpm build`, output `dist`,
  environment `NODE_VERSION=22`, `SITE_URL=https://<your domain>`.
- **Netlify**: base directory `website`, build command `pnpm build`, publish directory `website/dist`,
  `NODE_VERSION=22`, `SITE_URL=https://<your domain>`.

Root-relative links in the docs (`/docs/...`) get `BASE_PATH` added at build time; in components use `url()` from
`src/lib/url.ts`.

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
- Code blocks use Shiki's dual themes (`github-light` / `github-dark-dimmed`, `astro.config.mjs` and `CodeTabs.astro`)
  and follow `data-theme` through the `--shiki-*` variables.
- Trust cues (hero, console mock-up) are `trust` in `src/data/site.config.ts`. Only claims the source backs: no
  certifications, SLAs, customer logos or "tamper-proof" audit.
