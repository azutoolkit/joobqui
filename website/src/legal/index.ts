// The registry of legal documents: docs.json says which exist (slug, title, order); the Markdown next to it is the text.
import registry from './docs.json';

export interface LegalHeading {
  depth: number;
  slug: string;
  text: string;
}
export interface LegalDoc {
  slug: string;
  file: string;
  title: string;
  short: string;
  description: string;
  footer: boolean;
}
interface LegalModule {
  Content: (props: Record<string, unknown>) => unknown;
  getHeadings: () => LegalHeading[];
}

const modules = import.meta.glob<LegalModule>('./*.md', { eager: true });

const RESERVED = new Set(['docs', '_astro', 'sitemap.xml', 'robots.txt', 'favicon.svg', '404', 'index']);
for (const doc of registry) {
  if (!/^[a-z][a-z0-9-]*$/.test(doc.slug) || RESERVED.has(doc.slug)) throw new Error(`src/legal/docs.json: "${doc.slug}" is not a usable page slug`);
}

export const legalDocs: LegalDoc[] = registry;

export function legalModule(doc: LegalDoc): LegalModule {
  const module = modules[`./${doc.file}.md`];
  if (!module) throw new Error(`src/legal/${doc.file}.md is listed in docs.json but does not exist`);
  return module;
}
