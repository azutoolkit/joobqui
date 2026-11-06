// The docs are not written here: they are the self-hosted console's documentation catalog
// (frontend/utils/documentationCatalog.ts, rendered in the console by components/common/DocumentationPortal.vue),
// read at build time. This module decides which catalog entries the website publishes and under which URL.
import {
  DOCUMENTATION_CATALOG,
  type DocQuadrant,
  type RawDocEntry,
} from '../generated/documentationCatalog';
import { resolveRelativeDocLink } from '../generated/documentation';

/**
 * Left out of the website: the console's "Creator Architecture" section (quadrant `runbooks`, the pages for the
 * "Creator / Platform" role: monorepo and local development, SaaS control-plane and tenant operations, the
 * operations agent internals, the licensing engine). Pages only about operating the platform itself.
 */
const EXCLUDED_QUADRANTS: DocQuadrant[] = ['runbooks'];

/** True for entries that only the Creator / Platform role reads, wherever they are filed. */
function platformOnly(entry: RawDocEntry): boolean {
  return EXCLUDED_QUADRANTS.includes(entry.quadrant) || entry.roles.every((role) => role === 'creator');
}

export interface WebsiteDoc {
  entry: RawDocEntry;
  /** Path below /docs: '' for the introduction, the folder for a section's README, else the catalog id. */
  slug: string;
  /** The sidebar section: a `docsSections` dir, or 'overview' for the introduction. */
  section: string;
  /** Position in the catalog, which is the console's reading order. */
  order: number;
  /**
   * The catalog's introduction and section READMEs: navigation pages of the console. On the website /docs and
   * /docs/<section> are the JoobQ book's introduction and section landings (src/lib/docs-tree.ts) instead, so these
   * are not published; links to them still resolve to those URLs.
   */
  landing: boolean;
}

function slugFor(entry: RawDocEntry): string {
  if (entry.file === 'README.md') return '';
  if (entry.file.endsWith('/README.md')) return entry.file.slice(0, -'/README.md'.length);
  return entry.id;
}

export const websiteDocs: WebsiteDoc[] = DOCUMENTATION_CATALOG.flatMap((entry, order) =>
  platformOnly(entry) ? [] : [{ entry, slug: slugFor(entry), section: entry.quadrant, order, landing: entry.file.endsWith('README.md') }],
);

const byId = new Map(websiteDocs.map((doc) => [doc.entry.id, doc]));
const excludedIds = new Set(DOCUMENTATION_CATALOG.filter(platformOnly).map((entry) => entry.id));

export type LinkTarget =
  | { kind: 'page'; href: string }
  | { kind: 'excluded' }
  | { kind: 'keep' }
  | { kind: 'unknown' };

/**
 * Where a link written in a catalog page (relative to the page's `file`, GitBook style: `../how-to/x.md#y`)
 * goes on the website. Uses the console's own resolver, so both follow links the same way.
 */
export function linkTarget(href: string, file: string): LinkTarget {
  if (/^(https?:|mailto:|#)/.test(href)) return { kind: 'keep' };
  const id = resolveRelativeDocLink(href, file);
  if (!id) return { kind: 'unknown' };
  if (excludedIds.has(id)) return { kind: 'excluded' };
  const doc = byId.get(id);
  if (!doc) return { kind: 'unknown' };
  const anchor = href.includes('#') ? `#${href.split('#')[1]}` : '';
  return { kind: 'page', href: `/docs${doc.slug ? `/${doc.slug}` : ''}${anchor}` };
}

/** Titles without the leading emoji the console uses as an icon ("🚀 Get Started" -> "Get Started"). */
export function plainTitle(text: string): string {
  return text.replace(/^(?:\p{Extended_Pictographic}|\uFE0F|\u200D|\s)+/u, '').trim();
}
