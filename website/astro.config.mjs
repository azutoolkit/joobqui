import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';

// Deployment target. Render (render.yaml) serves the site from the domain root;
// set BASE_PATH only when hosting under a sub-path (e.g. GitHub Pages: /joobqui).
const site = process.env.SITE_URL ?? 'https://joobq-website.onrender.com';
const base = process.env.BASE_PATH ?? '/';

// Docs pages link to each other as "/docs/...": prefix those links with the base path.
function rehypeBaseLinks() {
  const prefix = base.replace(/\/$/, '');
  const walk = (node) => {
    if (node.type === 'element' && node.tagName === 'a') {
      const href = node.properties?.href;
      if (typeof href === 'string' && href.startsWith('/') && !href.startsWith('//')) {
        node.properties.href = `${prefix}${href}`;
      }
    }
    node.children?.forEach(walk);
  };
  return (tree) => walk(tree);
}

export default defineConfig({
  site,
  base,
  output: 'static',
  trailingSlash: 'ignore',
  // URLs of the hand-written docs that the catalog's pages replaced (see MAINTAINING.md, "Docs").
  redirects: {
    '/docs/tutorials/first-10-minutes': '/docs/tutorials/01-first-10-minutes',
    '/docs/tutorials/first-durable-workflow': '/docs/tutorials/02-your-first-durable-workflow',
    '/docs/tutorials/schedules-and-alerts': '/docs/tutorials/03-schedules-and-alerts',
    '/docs/how-to/seal-sensitive-payloads': '/docs/how-to/seal-sensitive-job-payloads',
    '/docs/reference/cli-and-worker-sdk': '/docs/reference/worker-sdk',
    '/docs/reference/console-rbac-matrix': '/docs/reference/console-and-rbac-matrix',
    '/docs/reference/rest-api-webhooks-and-metrics': '/docs/reference/api-and-webhooks',
    '/docs/explanation/security-audit-and-payload-redaction': '/docs/explanation/security-audit-and-redaction',
    '/docs/explanation/workflows-event-history-and-sagas': '/docs/explanation/workflow-execution-and-sagas',
  },
  markdown: {
    rehypePlugins: [rehypeBaseLinks],
    shikiConfig: {
      // Both themes are emitted as CSS variables; global.css picks one from data-theme.
      themes: { light: 'github-light', dark: 'github-dark-dimmed' },
      defaultColor: false,
      wrap: false,
    },
  },
  vite: {
    plugins: [tailwindcss()],
    // The docs come from the console's catalog in ../frontend/utils (src/lib/catalog.ts). Left to itself, Vite's esbuild
    // pass reads the nearest tsconfig, frontend/tsconfig.json, which extends Nuxt's generated .nuxt/tsconfig.json: that
    // only exists after `nuxi prepare`, so clean checkouts (Render, CI) failed. A fixed tsconfigRaw string skips the
    // lookup; it holds the options of astro/tsconfigs/base that affect transpiling (strict only affects type checks,
    // which `astro check` still does with tsconfig.json).
    esbuild: {
      tsconfigRaw: JSON.stringify({ compilerOptions: { target: 'ESNext', verbatimModuleSyntax: true, jsx: 'preserve' } }),
    },
  },
});
