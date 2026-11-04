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
  },
});
