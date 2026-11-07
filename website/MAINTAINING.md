# Maintaining the website

Astro 5 + Tailwind CSS 4, fully static. Node 22 and pnpm.

```bash
cd website
pnpm install
pnpm dev       # http://localhost:4321
pnpm build     # astro check + static build into dist/
pnpm check:links  # after a build: every internal link and #anchor of dist/ resolves
pnpm preview   # serve dist/
```

Copy lives in `src/data/`; the docs come from the console (below). Components (`src/components/`) only lay it out.

## 1. Docs: the JoobQ book, the console's catalog and two sections of our own

`/docs` is one set of docs from three sources, read at build time:

- **The JoobQ book** (Core and Pro): `docs/` of [azutoolkit/joobq](https://github.com/azutoolkit/joobq), also its
  GitBook. `scripts/sync-core-docs.mjs` downloads it at the commit pinned in `JOOBQ_REF` (the public codeload
  tarball over HTTPS, no token) into `src/generated/core-docs/` and `src/generated/coreDocs.ts`. To publish a change
  to the book, merge it in joobq, then move `JOOBQ_REF` to that commit here. To preview an unpushed change, run
  `JOOBQ_DOCS_DIR=/path/to/joobq/docs pnpm dev`.
- **The console's catalog** (JoobQUI): `frontend/utils/documentationCatalog.ts` (shown in the console by
  `components/common/DocumentationPortal.vue`), so the website and the console cannot drift.
  `scripts/sync-catalog.mjs` copies it and `documentation.ts` into `src/generated/`; the website imports those
  copies, never files under `frontend/`, because compiling a file there makes Vite read `frontend/tsconfig.json`,
  which needs Nuxt's generated `.nuxt/` and so fails in a clean checkout.
  The catalog is generated from `docs/*.md` (order and labels from `docs/SUMMARY.md`): after changing a page, run
  `pnpm docs:catalog` in `frontend/` (`scripts/generate-documentation-catalog.mjs`) and commit the result.

- **The website's own sections**, Self-hosted (`/docs/self-hosted`) and Control plane (`/docs/control-plane`): the
  Markdown in `src/docs/self-hosted/` and `src/docs/control-plane/` (`src/lib/site-docs.ts`), in the catalog's GitBook
  syntax. They live here because the book's four landings (in azutoolkit/joobq) are the only lists of the other sections,
  and pages added to the catalog would change the console's documentation, whose tests pin it
  (`frontend/tests/documentation.test.ts`). Each folder has a `README.md` landing in the book's landing format, listing
  its pages (`* [Label](page.md) · JoobQUI`); the same checks apply (a page listed nowhere, twice or missing fails the
  build). Links: `page.md` or `../control-plane/page.md` between these pages (an unknown one fails the build), `/docs/...`
  to a page of the book or the catalog (checked by `pnpm check:links`). Customer pages only: running the SaaS itself stays
  out, as below.

`pnpm dev`, `pnpm check` and `pnpm build` run both scripts first; `src/generated/` is git-ignored. Restart `pnpm dev`
after a change: the sources are read when the content layer loads.

**Navigation.** The book's `README.md` is the Introduction (`/docs`). Its four sections (`tutorials`, `how-to`,
`reference`, `explanation`) each have a landing `README.md` that lists the section's pages by area (Getting Started,
Core, Advanced, Production Ops) with scope labels, the book's own pages and the catalog's side by side:

```md
## Production Ops

* [Deploy workers](deploy-workers.md) · Core · Pro
* [Triage, redrive and export dead letters](https://joobq-website.onrender.com/docs/how-to/triage-and-redrive-dead-letters) · JoobQUI
* Pause queues during an outage · Core · JoobQUI · coming soon
```

A relative link is a page of the book, a link to `https://joobq-website.onrender.com/docs/...` is a catalog page (or
a page of the website's own), and an entry without a link is planned (shown on the landing as "Coming soon", not in
the sidebar). `· Preview` marks a preview feature. So a new catalog page is published only once a landing in the
book lists it: the build fails when a published page is listed nowhere or twice, or a listed page does not exist.

| What | Where |
| --- | --- |
| The tree: sections, areas, order, scope labels | `src/lib/docs-tree.ts`, from the landings (`src/lib/core-docs.ts` parses the book) |
| Which catalog entries are published, and their URLs | `src/lib/catalog.ts`. Left out: the console's "Creator Architecture" section (quadrant `runbooks`: monorepo and local development, SaaS control-plane and tenant operations, the operations agent internals, the licensing engine), any entry whose only role is `creator` ("Creator / Platform"), and the catalog's own introduction and section READMEs (the book's take their URLs). URLs: the catalog id below `/docs` (`/docs/how-to/connect-your-environment`) |
| URLs of the book's pages | The file without `.md` below `/docs` (`docs/how-to/deploy-workers.md` is `/docs/how-to/deploy-workers`); a section's `README.md` is the section (`/docs/how-to`). The book's maintainer pages (`validation.md`, `releasing.md`) stay in the GitBook only |
| GitBook syntax | `src/lib/gitbook.ts` turns `{% hint %}`, `{% tabs %}` / `{% tab %}`, `{% stepper %}` / `{% step %}`, `{% code title lineNumbers %}`, `<table data-view="cards">` (with the console's `parseCardsTable`) and `<details>` into HTML; the styles are the `.doc-*` rules in `src/styles/global.css`. Fenced ` ```mermaid ` blocks become diagrams in the browser (see "Mermaid" below). Language tab groups (two or more tabs named Crystal, Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET) follow one choice per page, saved in `localStorage` key `joobq-docs-language` (`src/components/DocsLanguageTabs.astro`) |
| Links between pages | Written as in GitBook (`../how-to/x.md#anchor`). Catalog pages: resolved with the console's `resolveRelativeDocLink`; a link to a left-out page becomes plain text, and a table row or list item that only links to left-out pages is dropped. Book pages: `coreLinkTarget` in `src/lib/core-docs.ts`; a link out of `docs/` (an example program) goes to the file on GitHub at the pinned commit |
| The collection | `src/content.config.ts`: a content loader over both sources; Astro's Markdown pipeline (`astro.config.mjs`) renders each page |
| Sidebar sections | `docsSections` in `src/data/site.config.ts` (labels and blurbs); areas and pages follow the landings. The last two (`self-hosted`, `control-plane`) are `SITE_SECTIONS` of `src/lib/site-docs.ts` |
| Pages of the website's own | `src/pages/docs/...` plus an entry in `extraDocs` (`src/lib/docs-tree.ts`), e.g. `reference/sdk-installation` (from `src/data/sdks.ts`), listed in a landing like any page |
| Old URLs | `redirects` in `astro.config.mjs`: the hand-written pages' URLs to their catalog pages, and the book's paths before its Diátaxis sections (`/docs/guides/jobs`, ...) to their new pages |

Every API, flag and variable a page names must exist in the source (`src/` of joobq, joobq-pro, joobqui): check
the page before publishing it.

Render (`render.yaml`, service `joobq-website`) rebuilds on changes under `website/**` and to
`frontend/utils/documentation*.ts`. A change to the book in joobq cannot trigger it: moving `JOOBQ_REF` (under
`website/`) is what redeploys the site with it.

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
| Hero code tabs | `src/data/code-examples.ts`: regions of the conformance workers (`examples/conformance/<lang>/`) and the docs site's Quickstart commands, copied unchanged (dedented), never written for the page |
| SDK install tabs (landing page and `/docs/reference/sdk-installation`) | `src/data/sdks.ts`: only install methods that work today (path dependencies for the 8 SDKs, none is on a registry) |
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
