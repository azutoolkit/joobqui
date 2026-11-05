import { defineCollection } from 'astro:content';
import { z } from 'astro/zod';
import type { Loader } from 'astro/loaders';
import { plainTitle, websiteDocs } from './lib/catalog';
import { gitbookToMarkdown } from './lib/gitbook';

// The docs collection is built from the self-hosted console's documentation catalog
// (frontend/utils/documentationCatalog.ts), so the website and the console cannot drift. src/lib/catalog.ts
// picks the entries (everything but the Creator / Platform pages) and their URLs; src/lib/gitbook.ts turns
// GitBook's {% hint %}, {% tabs %}, {% code %}, card tables and mermaid blocks into HTML; Astro's Markdown
// pipeline (astro.config.mjs) renders the rest.
const catalog: Loader = {
  name: 'joobqui-docs-catalog',
  async load({ store, renderMarkdown, parseData }) {
    store.clear();
    for (const doc of websiteDocs) {
      const body = gitbookToMarkdown(doc.entry.markdown, doc.entry.file);
      const id = doc.slug || 'index';
      const data = await parseData({
        id,
        data: {
          title: plainTitle(doc.entry.title),
          navLabel: plainTitle(doc.entry.navLabel),
          description: doc.entry.description,
          section: doc.section,
          order: doc.order,
          roles: doc.entry.roles,
          readTimeMinutes: doc.entry.readTimeMinutes,
          source: doc.entry.file,
        },
      });
      store.set({ id, data, body, rendered: await renderMarkdown(body) });
    }
  },
};

const docs = defineCollection({
  loader: catalog,
  schema: z.object({
    title: z.string(),
    navLabel: z.string(),
    description: z.string(),
    /** A docsSections dir (src/data/site.config.ts), or 'overview' for the introduction. */
    section: z.string(),
    /** Position in the catalog: sorts the sidebar. */
    order: z.number(),
    roles: z.array(z.string()),
    readTimeMinutes: z.number(),
    /** The page's file in the catalog (and in docs/ of the repository it was generated from). */
    source: z.string(),
  }),
});

export const collections = { docs };
