import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import type { Loader } from 'astro/loaders';
import { plainTitle, websiteDocs } from './lib/catalog';
import { coreIntro, coreLinkTarget, corePages, landings } from './lib/core-docs';
import { treePage } from './lib/docs-tree';
import { siteLandings, siteLinkTarget, sitePages } from './lib/site-docs';
import { gitbookToMarkdown } from './lib/gitbook';

// The docs collection merges two sources (see src/lib/docs-tree.ts for the navigation):
// - the JoobQ Core and Pro book (docs/ of azutoolkit/joobq at a pinned ref, src/lib/core-docs.ts): the
//   introduction (/docs), the four section landings (/docs/<section>) and the Core and Pro pages;
// - the self-hosted console's documentation catalog (frontend/utils/documentationCatalog.ts, src/lib/catalog.ts):
//   the JoobQUI pages, everything but the Creator / Platform pages;
// - the website's own sections, Self-hosted and Control plane (src/docs/, src/lib/site-docs.ts): their landings
//   (/docs/<section>) and pages.
// src/lib/gitbook.ts turns GitBook's {% hint %}, {% tabs %}, {% code %}, card tables and mermaid blocks into HTML,
// with each source's own link resolver; Astro's Markdown pipeline (astro.config.mjs) renders the rest.
const docsLoader: Loader = {
  name: 'joobq-docs',
  async load({ store, renderMarkdown, parseData }) {
    store.clear();
    const add = async (id: string, body: string, data: Record<string, unknown>) => {
      const parsed = await parseData({ id, data });
      store.set({ id, data: parsed, body, rendered: await renderMarkdown(body) });
    };
    const meta = (slug: string) => {
      const page = treePage(slug);
      return { navLabel: page?.navLabel ?? '', section: page?.section ?? '', area: page?.area ?? '', scopes: page?.scopes ?? [], status: page?.status };
    };

    await add('index', gitbookToMarkdown(coreIntro.markdown, coreIntro.file, coreLinkTarget), {
      kind: 'intro',
      title: coreIntro.title,
      navLabel: coreIntro.title,
      description: coreIntro.description,
      section: 'overview',
      area: '',
      scopes: [],
      roles: [],
      source: `joobq/docs/${coreIntro.file}`,
    });
    for (const landing of landings) {
      await add(landing.section, gitbookToMarkdown(landing.intro, landing.page.file, coreLinkTarget), {
        kind: 'landing',
        title: landing.page.title,
        navLabel: landing.page.title,
        description: landing.page.description,
        section: landing.section,
        area: '',
        scopes: [],
        roles: [],
        source: `joobq/docs/${landing.page.file}`,
      });
    }
    for (const page of corePages.filter((p) => p.slug && !p.file.endsWith('README.md'))) {
      await add(page.slug, gitbookToMarkdown(page.markdown, page.file, coreLinkTarget), {
        kind: 'page',
        title: page.title,
        description: page.description,
        ...meta(page.slug),
        roles: [],
        source: `joobq/docs/${page.file}`,
      });
    }
    for (const landing of siteLandings) {
      await add(landing.section, gitbookToMarkdown(landing.intro, landing.page.file, siteLinkTarget), {
        kind: 'landing',
        title: landing.page.title,
        navLabel: landing.page.title,
        description: landing.page.description,
        section: landing.section,
        area: '',
        scopes: [],
        roles: [],
        source: `joobqui/website/src/docs/${landing.page.file}`,
      });
    }
    for (const page of sitePages.filter((p) => !p.file.endsWith('/README.md'))) {
      await add(page.slug, gitbookToMarkdown(page.markdown, page.file, siteLinkTarget), {
        kind: 'page',
        title: page.title,
        description: page.description,
        ...meta(page.slug),
        roles: [],
        source: `joobqui/website/src/docs/${page.file}`,
      });
    }
    for (const doc of websiteDocs.filter((d) => !d.landing)) {
      await add(doc.slug, gitbookToMarkdown(doc.entry.markdown, doc.entry.file), {
        kind: 'page',
        title: plainTitle(doc.entry.title),
        description: doc.entry.description,
        ...meta(doc.slug),
        roles: doc.entry.roles,
        readTimeMinutes: doc.entry.readTimeMinutes,
        source: `joobqui/docs/${doc.entry.file}`,
      });
    }
  },
};

const docs = defineCollection({
  loader: docsLoader,
  schema: z.object({
    /** 'intro' is /docs, 'landing' a section's page (/docs/<section>), 'page' everything else. */
    kind: z.enum(['intro', 'landing', 'page']),
    title: z.string(),
    /** The section landing's label for the page: the sidebar text. */
    navLabel: z.string(),
    description: z.string(),
    /** A docsSections dir (src/data/site.config.ts), or 'overview' for the introduction. */
    section: z.string(),
    /** The area within the section (Getting Started, Core, Advanced, Production Ops). */
    area: z.string(),
    /** Which products the page covers: Core, Pro, JoobQUI. */
    scopes: z.array(z.string()),
    /** Preview: the feature is an authoring or runtime preview. */
    status: z.string().optional(),
    roles: z.array(z.string()),
    readTimeMinutes: z.number().optional(),
    /** The page's source file: joobq/docs/... (the book), joobqui/docs/... (the console catalog) or joobqui/website/src/docs/... */
    source: z.string(),
  }),
});

export const collections = { docs };
