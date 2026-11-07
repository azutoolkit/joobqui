// The /docs navigation: the Introduction, then the four Diátaxis sections, each grouped by area.
//
// The order, the areas and the scope labels come from the landing README of each section in the JoobQ book
// (src/lib/core-docs.ts), which lists the book's own pages (Core and Pro) and the console catalog's pages
// (JoobQUI, src/lib/catalog.ts) side by side. Building this tree fails the build when a published page is
// listed nowhere, listed twice, or listed but missing, so neither source can drop a page silently.
// After them come the website's own sections (Self-hosted, Control plane: src/lib/site-docs.ts), whose landings use
// the same format and the same checks.
import { site } from '../data/site.config';
import { plainTitle, websiteDocs } from './catalog';
import { corePage, corePages, landings, type Scope, type Status } from './core-docs';
import { siteLandings, sitePages } from './site-docs';

/** Pages of the website's own (src/pages/docs/...), listed in the landings like any other page. */
export const extraDocs: { slug: string; title: string; description: string }[] = [
  {
    slug: 'reference/sdk-installation',
    title: 'Install the SDKs',
    description: 'Add JoobQ to a project in each of the 9 languages: the Crystal shards and the 8 worker SDKs.',
  },
];

export type Origin = 'core' | 'catalog' | 'extra' | 'site';

export interface TreePage {
  slug: string;
  /** The landing's label: the sidebar text. */
  navLabel: string;
  title: string;
  description: string;
  section: string;
  area: string;
  scopes: Scope[];
  status?: Status;
  origin: Origin;
}

export interface PlannedPage {
  planned: true;
  navLabel: string;
  scopes: Scope[];
}

export interface TreeArea {
  area: string;
  /** In landing order, planned pages included. */
  entries: (TreePage | PlannedPage)[];
  pages: TreePage[];
}

export interface TreeSection {
  dir: string;
  label: string;
  blurb: string;
  areas: TreeArea[];
}

const catalogBySlug = new Map(websiteDocs.filter((doc) => !doc.landing).map((doc) => [doc.slug, doc]));
const extraBySlug = new Map(extraDocs.map((doc) => [doc.slug, doc]));
const siteBySlug = new Map(sitePages.filter((page) => !page.file.endsWith('/README.md')).map((page) => [page.slug, page]));
const problems: string[] = [];
const seen = new Map<string, string>();

function resolve(section: string, area: string, entry: (typeof landings)[number]['areas'][number]['entries'][number]): TreePage | PlannedPage {
  const base = { navLabel: entry.label, section, area, scopes: entry.scopes, status: entry.status };
  if (!entry.target) return { planned: true, navLabel: entry.label, scopes: entry.scopes };
  let page: TreePage | undefined;
  if (entry.target.kind === 'core') {
    const core = corePage(entry.target.file);
    if (core) page = { ...base, slug: core.slug, title: core.title, description: core.description, origin: 'core' };
    else problems.push(`${section}/README.md lists ${entry.target.file}, which is not in the book`);
  } else {
    const slug = entry.target.slug;
    const catalog = catalogBySlug.get(slug);
    const extra = extraBySlug.get(slug);
    const own = siteBySlug.get(slug);
    if (catalog) {
      page = { ...base, slug, title: plainTitle(catalog.entry.title), description: catalog.entry.description, origin: 'catalog' };
    } else if (extra) page = { ...base, slug, title: extra.title, description: extra.description, origin: 'extra' };
    else if (own) page = { ...base, slug, title: own.title, description: own.description, origin: 'site' };
    else problems.push(`${section}/README.md links to /docs/${slug}, which is no published page`);
  }
  if (!page) return { planned: true, navLabel: entry.label, scopes: entry.scopes };
  if (seen.has(page.slug)) problems.push(`/docs/${page.slug} is listed twice (${seen.get(page.slug)} and ${section})`);
  seen.set(page.slug, section);
  return page;
}

export const docsTree: TreeSection[] = site.docsSections.map((section) => {
  const landing = [...landings, ...siteLandings].find((l) => l.section === section.dir);
  if (!landing) throw new Error(`docs: no landing for section ${section.dir}`);
  return {
    ...section,
    areas: landing.areas.map(({ area, entries }) => {
      const resolved = entries.map((entry) => resolve(section.dir, area, entry));
      return { area, entries: resolved, pages: resolved.filter((e): e is TreePage => !('planned' in e)) };
    }),
  };
});

const listedCore = new Set(corePages.filter((p) => p.slug !== '' && !p.file.endsWith('/README.md')).map((p) => p.slug));
for (const slug of [...listedCore, ...catalogBySlug.keys(), ...extraBySlug.keys(), ...siteBySlug.keys()]) {
  if (!seen.has(slug)) problems.push(`/docs/${slug} is published but no section landing lists it`);
}
for (const slug of catalogBySlug.keys()) {
  if (listedCore.has(slug)) problems.push(`/docs/${slug} is both a catalog page and a page of the JoobQ book`);
}
if (problems.length) throw new Error(`docs navigation:\n- ${problems.join('\n- ')}`);

export const treePages: TreePage[] = docsTree.flatMap((s) => s.areas.flatMap((a) => a.pages));
export const treePage = (slug: string) => treePages.find((p) => p.slug === slug);
