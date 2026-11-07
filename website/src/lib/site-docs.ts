// The website's own docs sections (Self-hosted, Control plane): Markdown in src/docs/<section>/, in the GitBook syntax
// the catalog uses. They are not in the JoobQ book or in the console's catalog, because a section exists only where a
// landing lists its pages and the book's four landings are maintained in azutoolkit/joobq; and adding pages to the
// catalog changes the console's documentation, which its own tests pin.
//
// Each section folder has a README.md landing in the book's landing format (`## Area`, then
// `* [Label](page.md) · JoobQUI` entries) and the pages it lists. Links in these pages:
//   page.md, ../other-section/page.md   another page of the website's own sections
//   /docs/...                            a page of the book or the catalog (checked on dist/ by `pnpm check:links`)
//   https://...                          kept
// A relative link to anything else fails the build.
import { parsePage, parseLandingPage, type CorePage, type Landing } from './core-docs';
import type { LinkTarget } from './catalog';

/** The sections, in sidebar order after the book's four. Their labels and blurbs are in `docsSections`. */
export const SITE_SECTIONS = ['self-hosted', 'control-plane'] as const;

const files = import.meta.glob('../docs/**/*.md', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

/** Joins and normalises '/'-separated paths ('a/b', '../c' -> 'a/c'). */
function joinPath(...parts: string[]): string {
  const out: string[] = [];
  for (const segment of parts.join('/').split('/')) {
    if (!segment || segment === '.') continue;
    if (segment === '..') out.pop();
    else out.push(segment);
  }
  return out.join('/');
}

const slugFor = (file: string) => (file.endsWith('/README.md') ? file.slice(0, -'/README.md'.length) : file.replace(/\.md$/, ''));

/** Every page, by its path below src/docs ("self-hosted/install.md"); `slug` is its path below /docs. */
export const sitePages: CorePage[] = Object.entries(files).map(([path, text]) => {
  const file = path.replace(/^\.\.\/docs\//, '');
  return { ...parsePage(file, text), slug: slugFor(file) };
});

const byFile = new Map(sitePages.map((page) => [page.file, page]));

for (const page of sitePages) {
  const section = page.file.split('/')[0]!;
  if (!(SITE_SECTIONS as readonly string[]).includes(section) || page.file.split('/').length !== 2) {
    throw new Error(`site docs: ${page.file} is not a page of one of ${SITE_SECTIONS.join(', ')}`);
  }
}

/** Where a relative link of a site page goes: another site page, or the build stops. */
function siteFile(href: string, file: string): CorePage {
  const [path] = href.split('#');
  const target = joinPath(file.split('/').slice(0, -1).join('/'), path ?? '');
  const page = byFile.get(target) ?? byFile.get(`${target.replace(/\/$/, '')}/README.md`);
  if (!page) throw new Error(`site docs: ${file} links to ${href}, which is no page of src/docs`);
  return page;
}

export const siteLandings: Landing[] = SITE_SECTIONS.map((section) => {
  const page = byFile.get(`${section}/README.md`);
  if (!page) throw new Error(`site docs: src/docs/${section}/README.md is missing`);
  return parseLandingPage(section, page, (href) => {
    if (href.startsWith('/docs/')) return { kind: 'site', slug: href.slice('/docs/'.length).replace(/\/$/, '') };
    if (/^https?:/.test(href)) throw new Error(`site docs: ${page.file} lists an external page (${href})`);
    return { kind: 'site', slug: siteFile(href, page.file).slug };
  });
});

/** The link resolver of site pages (src/lib/gitbook.ts). */
export function siteLinkTarget(href: string, file: string): LinkTarget {
  if (/^(https?:|mailto:|#)/.test(href)) return { kind: 'keep' };
  if (href.startsWith('/docs')) return { kind: 'keep' };
  const anchor = href.includes('#') ? `#${href.split('#')[1]}` : '';
  return { kind: 'page', href: `/docs/${siteFile(href, file).slug}${anchor}` };
}
