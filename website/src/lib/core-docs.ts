// The JoobQ Core and Pro book (docs/ of azutoolkit/joobq), copied by scripts/sync-core-docs.mjs at a pinned ref.
//
// Its SUMMARY.md has the Introduction (README.md) and four Diátaxis sections; each section's README.md is the
// landing page that lists the section's pages by area, with scope labels, in this form:
//
//   ## Core
//   * [Write and enqueue jobs](write-and-enqueue-jobs.md) · Core
//   * [Triage dead letters](https://joobq-website.onrender.com/docs/how-to/triage-and-redrive-dead-letters) · JoobQUI
//   * Rate-limit a job class · Pro · coming soon
//
// A relative link is a page of the book; a link to this website's /docs is a console catalog page (or a page of the
// website's own); an entry without a link is planned. joobq's scripts/check_docs.py checks this format.
import { CORE_DOCS, CORE_DOCS_REF } from '../generated/coreDocs';
import type { LinkTarget } from './catalog';

/** Joins and normalises '/'-separated paths ('a/b', '../c' -> 'a/c'); a leading '..' that cannot pop is kept. */
function joinPath(...parts: string[]): string {
  const out: string[] = [];
  for (const segment of parts.join('/').split('/')) {
    if (!segment || segment === '.') continue;
    if (segment === '..' && out.length && out.at(-1) !== '..') out.pop();
    else out.push(segment);
  }
  return out.join('/');
}
const dirOf = (file: string) => file.split('/').slice(0, -1).join('/');

export const CORE_REPO = 'https://github.com/azutoolkit/joobq';
export const SECTIONS = ['tutorials', 'how-to', 'reference', 'explanation'] as const;
export const SCOPES = ['Core', 'Pro', 'JoobQUI'] as const;
export type Scope = (typeof SCOPES)[number];
export type Status = 'Preview' | 'coming soon';

/** The book's maintainer pages (release and validation notes): kept in the GitBook, not published here. */
const MAINTAINER_PAGES = new Set(['SUMMARY.md', 'validation.md', 'releasing.md']);
/** Links in the book to this site's docs, as the book writes them (it has to link to an absolute URL). */
const WEBSITE_DOCS = /^https:\/\/joobq-website\.onrender\.com\/docs(?:\/(.*?))?\/?(#.*)?$/;

export interface CorePage {
  /** Path in the book, e.g. "how-to/write-and-enqueue-jobs.md". */
  file: string;
  /** Path below /docs: '' for the introduction, the section for a landing README, else the file without ".md". */
  slug: string;
  title: string;
  description: string;
  /** The page without its front matter. */
  markdown: string;
}

function slugFor(file: string): string {
  if (file === 'README.md') return '';
  if (file.endsWith('/README.md')) return file.slice(0, -'/README.md'.length);
  return file.replace(/\.md$/, '');
}

export function parsePage(file: string, text: string): CorePage {
  const front = text.match(/^---\n([\s\S]*?)\n---\n/);
  const description = front?.[1]?.match(/^description:\s*(.+)$/m)?.[1]?.trim() ?? '';
  const markdown = front ? text.slice(front[0].length) : text;
  const title = markdown.match(/^#\s+(.+)$/m)?.[1]?.trim() ?? file;
  return { file, slug: slugFor(file), title, description, markdown };
}

export const corePages: CorePage[] = Object.entries(CORE_DOCS)
  .filter(([file]) => !MAINTAINER_PAGES.has(file))
  .map(([file, text]) => parsePage(file, text));

const byFile = new Map(corePages.map((page) => [page.file, page]));

export const coreIntro: CorePage = byFile.get('README.md')!;

export interface LandingEntry {
  label: string;
  /** Book file ("how-to/x.md"), or the site slug of a catalog/website page ("how-to/y"); none when planned. */
  target?: { kind: 'core'; file: string } | { kind: 'site'; slug: string };
  scopes: Scope[];
  status?: Status;
}

export interface Landing {
  /** A book section, or a website section (src/lib/site-docs.ts). */
  section: string;
  page: CorePage;
  /** The landing's text before its first area. */
  intro: string;
  areas: { area: string; entries: LandingEntry[] }[];
}

const ENTRY = /^\* (?:\[([^\]]+)\]\(([^)\s]+)\)|([^[\]·]+?))((?: · (?:Core|Pro|JoobQUI))+)(?: · (Preview|coming soon))?$/;

/** Where a landing entry's link points: a book file, a site slug, or undefined when the link is not a page. */
export type LandingLink = (href: string) => LandingEntry['target'];

/** The book's way: a link to this website's /docs is a site page, any other link a page of the book. */
const bookLink =
  (section: string): LandingLink =>
  (href) => {
    const website = href.match(WEBSITE_DOCS);
    return website ? { kind: 'site', slug: website[1] ?? '' } : { kind: 'core', file: joinPath(section, href) };
  };

function parseLanding(section: (typeof SECTIONS)[number]): Landing {
  const page = byFile.get(`${section}/README.md`);
  if (!page) throw new Error(`core docs: the joobq book has no ${section}/README.md`);
  return parseLandingPage(section, page, bookLink(section));
}

/** A landing page in the book's format (`## Area`, then `* [Label](link) · Scope ...` entries). */
export function parseLandingPage(section: string, page: CorePage, link: LandingLink): Landing {
  const lines = page.markdown.split('\n');
  const first = lines.findIndex((line) => line.startsWith('## '));
  const areas: Landing['areas'] = [];
  for (const line of lines.slice(first)) {
    if (line.startsWith('## ')) areas.push({ area: line.slice(3).trim(), entries: [] });
    else if (line.startsWith('* ')) {
      const match = line.match(ENTRY);
      if (!match) throw new Error(`docs: ${page.file}: unreadable entry "${line}"`);
      const [, linked, href, plain, scopes, status] = match;
      const target = href ? link(href) : undefined;
      areas.at(-1)!.entries.push({
        label: (linked ?? plain)!.trim(),
        target,
        scopes: scopes!.split(' · ').filter(Boolean) as Scope[],
        status: status as Status | undefined,
      });
    }
  }
  const intro = lines.slice(0, first < 0 ? lines.length : first).join('\n');
  return { section, page, intro, areas };
}

export const landings: Landing[] = SECTIONS.map(parseLanding);

const blob = (path: string) => `${CORE_REPO}/blob/${CORE_DOCS_REF === 'local' ? 'master' : CORE_DOCS_REF}/${path}`;

/** Where a link written in a page of the book goes on this site (GitBook style, relative to the page's file). */
export function coreLinkTarget(href: string, file: string): LinkTarget {
  const website = href.match(WEBSITE_DOCS);
  if (website) return { kind: 'page', href: `/docs${website[1] ? `/${website[1]}` : ''}${website[2] ?? ''}` };
  if (/^(https?:|mailto:|#)/.test(href)) return { kind: 'keep' };
  const [path, anchor] = href.split('#');
  if (!path) return { kind: 'keep' };
  const target = joinPath(dirOf(file), path);
  const hash = anchor ? `#${anchor}` : '';
  // Outside docs/ (examples, source) or a maintainer page: the file on GitHub at the pinned ref.
  if (target.startsWith('../')) return { kind: 'page', href: blob(target.slice(3)) + hash };
  if (MAINTAINER_PAGES.has(target)) return { kind: 'page', href: blob(`docs/${target}`) + hash };
  const page = byFile.get(target) ?? byFile.get(`${target.replace(/\/$/, '')}/README.md`);
  if (!page) return { kind: 'unknown' };
  return { kind: 'page', href: `/docs${page.slug ? `/${page.slug}` : ''}${hash}` };
}

export function corePage(file: string): CorePage | undefined {
  return byFile.get(file);
}
