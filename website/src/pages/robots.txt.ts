// robots.txt: everything may be crawled; both sitemaps are named: the site's own and the documentation's, which VitePress
// writes at /docs/sitemap.xml (docs/site/.vitepress/config.mts). (The generated docs redirect stubs carry their own noindex.)
import type { APIRoute } from 'astro';
import { legalConfig } from '../legal/legal-config.mjs';

export const GET: APIRoute = ({ site }) => {
  const origin = (site ?? new URL(legalConfig.websiteUrl)).origin + import.meta.env.BASE_URL.replace(/\/$/, '');
  return new Response(`User-agent: *\nAllow: /\n\nSitemap: ${origin}/sitemap.xml\nSitemap: ${origin}/docs/sitemap.xml\n`, { headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
};
