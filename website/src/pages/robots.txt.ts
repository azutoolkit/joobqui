// robots.txt: everything may be crawled; the sitemap is named. (The generated docs redirect stubs carry their own noindex.)
import type { APIRoute } from 'astro';
import { legalConfig } from '../legal/legal-config.mjs';

export const GET: APIRoute = ({ site }) => {
  const origin = (site ?? new URL(legalConfig.websiteUrl)).origin + import.meta.env.BASE_URL.replace(/\/$/, '');
  return new Response(`User-agent: *\nAllow: /\n\nSitemap: ${origin}/sitemap.xml\n`, { headers: { 'Content-Type': 'text/plain; charset=utf-8' } });
};
