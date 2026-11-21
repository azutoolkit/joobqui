// sitemap.xml: the home page, the pages of the navigation, the enterprise brief, the error-code pages and the legal pages, on the site's own address (SITE_URL, as the canonical URLs use). The
// docs site (/docs) is built separately and has its own pages.
import type { APIRoute } from 'astro';
import { legalConfig } from '../legal/legal-config.mjs';
import { legalDocs } from '../legal';
import { pages } from '../data/pages';
import { errorCodes } from '../lib/errors.mjs';

export const GET: APIRoute = ({ site }) => {
  const origin = (site ?? new URL(legalConfig.websiteUrl)).origin + import.meta.env.BASE_URL.replace(/\/$/, '');
  // Drafts are noindex, so they stay out of the sitemap until legalConfig.reviewed is true.
  const slugs = legalConfig.reviewed ? legalDocs.map((doc) => doc.slug) : [];
  const entries = [`  <url><loc>${origin}/</loc></url>`, ...pages.map((page) => `  <url><loc>${origin}/${page.slug}</loc></url>`), `  <url><loc>${origin}/enterprise-ready</loc></url>`, `  <url><loc>${origin}/errors</loc></url>`, ...errorCodes.map((error) => `  <url><loc>${origin}/errors/${error.code}</loc></url>`), ...slugs.map((slug) => `  <url><loc>${origin}/${slug}</loc><lastmod>${legalConfig.lastUpdated}</lastmod></url>`)];
  const body = `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${entries.join('\n')}\n</urlset>\n`;
  return new Response(body, { headers: { 'Content-Type': 'application/xml; charset=utf-8' } });
};
