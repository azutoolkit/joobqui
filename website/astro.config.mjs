import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';
import { remarkLegalTokens } from './src/lib/remark-legal-tokens.mjs';

// Deployment target. The site is served from the domain root;
// set BASE_PATH only when hosting under a sub-path (e.g. GitHub Pages: /joobqui).
const site = process.env.SITE_URL ?? 'https://www.joobq.io';
const base = process.env.BASE_PATH ?? '/';

// /docs is not an Astro route: scripts/build-docs.mjs builds the VitePress site in ../docs/site into dist/docs after
// `astro build`, with redirect stubs for the old /docs URLs (scripts/docs-redirects.json). See MAINTAINING.md.
export default defineConfig({
  site,
  base,
  output: 'static',
  // {{tokens}} in src/legal/*.md come from src/legal/legal-config.mjs.
  markdown: { remarkPlugins: [remarkLegalTokens] },
  trailingSlash: 'ignore',
  // Legal pages that were cut or merged (2026-11-19): the old addresses stay as redirect stubs. scripts/check-legal.mjs
  // checks each one.
  redirects: { '/license': '/terms', '/cookies': '/privacy#cookies', '/dmca': '/acceptable-use', '/order-form': '/terms', '/refund': '/terms' },
  vite: {
    plugins: [tailwindcss()],
    // The site reads the repository's examples (src/lib/samples.ts) and the docs' console screenshots
    // (src/components/Shot.astro), which live above website/.
    server: { fs: { allow: ['..'] } },
  },
});
