import type { CollectionEntry } from 'astro:content';
import { docsTree, treePages, type TreePage, type TreeSection } from './docs-tree';

export type DocEntry = CollectionEntry<'docs'>;
export type { TreePage, TreeSection };

/** The introduction (the JoobQ book's README.md) is /docs itself. */
export const INDEX_ID = 'index';

/** The sidebar: the four sections, each with its areas and their pages (planned pages are only on the landings). */
export async function getSidebar(): Promise<TreeSection[]> {
  return docsTree;
}

/** Previous and next pages in sidebar order, for the footer of a docs page. A landing leads to its first page. */
export function neighbours(slug: string): { prev?: TreePage; next?: TreePage } {
  if (slug === '') return { next: treePages[0] };
  const index = treePages.findIndex((page) => page.slug === slug);
  if (index < 0) return { next: treePages.find((page) => page.section === slug) };
  return { prev: treePages[index - 1], next: treePages[index + 1] };
}

export const ROLE_LABELS: Record<string, string> = { developer: 'Developer', operator: 'Operator / SRE', admin: 'Security admin' };

/** The pill style of each scope label and status (the tokens in src/styles/global.css). */
export const LABEL_PILLS: Record<string, string> = {
  Core: 'pill-neutral',
  Pro: 'pill-pro',
  JoobQUI: 'pill-accent',
  Preview: 'pill-warn',
  'coming soon': 'pill-neutral',
};
