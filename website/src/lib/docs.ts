import { getCollection, type CollectionEntry } from 'astro:content';
import { site } from '../data/site.config';

export type DocEntry = CollectionEntry<'docs'>;

export interface SidebarPage {
  slug: string;
  title: string;
  description: string;
  order: number;
}

export interface SidebarSection {
  dir: string;
  label: string;
  blurb: string;
  pages: SidebarPage[];
}

/** The introduction (the catalog's README.md) is /docs itself. */
export const INDEX_ID = 'index';

/**
 * Pages of the website's own, next to the catalog's (src/pages/docs/...): where they sit in the sidebar.
 * `after` is the catalog page they follow.
 */
export const extraDocs: { section: string; after: string; page: Omit<SidebarPage, 'order'> }[] = [
  {
    section: 'reference',
    after: 'reference/worker-sdk',
    page: {
      slug: 'reference/sdk-installation',
      title: 'Install the SDKs',
      description: 'Add JoobQ to a project in each of the 9 languages: the Crystal shards and the 8 worker SDKs.',
    },
  },
];

/** The sidebar: one section per docsSections dir, pages in the catalog's order. */
export async function getSidebar(): Promise<SidebarSection[]> {
  const entries = (await getCollection('docs')).filter((entry) => entry.id !== INDEX_ID);
  return site.docsSections
    .map((section) => {
      const pages: SidebarPage[] = entries
        .filter((entry) => entry.data.section === section.dir)
        .map((entry) => ({ slug: entry.id, title: entry.data.navLabel, description: entry.data.description, order: entry.data.order }));
      for (const extra of extraDocs.filter((e) => e.section === section.dir)) {
        const after = pages.find((p) => p.slug === extra.after);
        pages.push({ ...extra.page, order: (after?.order ?? Number.MAX_SAFE_INTEGER) + 0.5 });
      }
      return { ...section, pages: pages.sort((a, b) => a.order - b.order) };
    })
    .filter((section) => section.pages.length > 0);
}

/** Previous and next pages in sidebar order, for the footer of a docs page. */
export function neighbours(sidebar: SidebarSection[], slug: string) {
  const flat = sidebar.flatMap((section) => section.pages);
  const index = flat.findIndex((page) => page.slug === slug);
  if (slug === '') return { prev: undefined, next: flat[0] };
  return { prev: index > 0 ? flat[index - 1] : undefined, next: index >= 0 ? flat[index + 1] : undefined };
}

export const ROLE_LABELS: Record<string, string> = { developer: 'Developer', operator: 'Operator / SRE', admin: 'Security admin' };
