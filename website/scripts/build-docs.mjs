// Builds the documentation site (VitePress, ../docs/site) into dist/docs, after `astro build`. Run by `pnpm build` from
// website/ (Render's build command); see MAINTAINING.md, "Docs". Steps, each one fatal:
//   1. in ../docs: npm ci, the generator (scripts/generate.mjs), vitepress build with DOCS_BASE=<BASE_PATH>docs/
//   2. copy docs/site/.vitepress/dist to dist/docs
//   3. redirect stubs: <page>/index.html for every <page>.html (Render serves no extensionless page.html), then one per
//      old /docs URL in docs-redirects.json that the new site has no file for
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { basename, dirname, join, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const website = join(dirname(fileURLToPath(import.meta.url)), '..');
const docs = join(website, '..', 'docs');
const dist = join(website, 'dist');
const out = join(dist, 'docs');
const base = (process.env.BASE_PATH ?? '/').replace(/\/?$/, '/');
const site = (process.env.SITE_URL ?? 'https://www.joobq.io').replace(/\/$/, '');

function run(command, args) {
  console.log(`build-docs: ${command} ${args.join(' ')}`);
  const result = spawnSync(command, args, {
    cwd: docs,
    stdio: 'inherit',
    env: { ...process.env, DOCS_BASE: `${base}docs/`, DOCS_HOME_URL: `${site}${base}` },
  });
  if (result.status !== 0) {
    console.error(`build-docs: ${command} ${args.join(' ')} failed (${result.error?.message ?? `exit ${result.status}`})`);
    process.exit(1);
  }
}

if (!existsSync(join(dist, 'index.html'))) {
  console.error('build-docs: no dist/index.html; run `astro build` first');
  process.exit(1);
}

run('npm', ['ci', '--no-audit', '--no-fund']);
run(process.execPath, ['scripts/generate.mjs']);
run(process.execPath, [join('node_modules', 'vitepress', 'bin', 'vitepress.js'), 'build', 'site']);

const built = join(docs, 'site', '.vitepress', 'dist');
if (!existsSync(join(built, 'index.html'))) {
  console.error('build-docs: vitepress produced no index.html');
  process.exit(1);
}
rmSync(out, { recursive: true, force: true });
cpSync(built, out, { recursive: true });

const htmlFiles = (dir) =>
  readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return name === 'assets' ? [] : htmlFiles(path);
    return name.endsWith('.html') ? [path] : [];
  });
const urlOf = (file) => `${base}docs/${relative(out, file).split(sep).join('/')}`.replace(/(^|\/)index\.html$/, '$1');
const has = (path) => {
  const local = join(out, path.replace(/^\/docs\/?/, ''));
  return [`${local}.html`, join(local, 'index.html')].some((f) => existsSync(f) && statSync(f).isFile());
};
const escape = (text) => text.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;');

function stub(path, target) {
  const href = escape(target);
  // An old URL that ended in .html (a page the site once served under that name) gets a file of that name.
  const local = join(out, path.replace(/^\/docs\/?/, ''));
  const file = local.endsWith('.html') ? local : join(local, 'index.html');
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(
    file,
    `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Moved</title>
<meta name="robots" content="noindex">
<meta http-equiv="refresh" content="0; url=${href}">
<link rel="canonical" href="${escape(site)}${href}">
</head>
<body>
<p>This page moved to <a href="${href}">${href}</a>.</p>
</body>
</html>
`,
  );
}

let pageStubs = 0;
for (const file of htmlFiles(out)) {
  const name = relative(out, file);
  if (basename(name) === 'index.html' || name === '404.html') continue;
  const path = `/docs/${name.slice(0, -'.html'.length).split(sep).join('/')}`;
  if (existsSync(join(out, path.slice('/docs/'.length), 'index.html'))) continue;
  stub(path, urlOf(file));
  pageStubs++;
}

const redirects = JSON.parse(readFileSync(join(website, 'scripts', 'docs-redirects.json'), 'utf8'));
let oldStubs = 0;
const missing = [];
for (const [from, to] of Object.entries(redirects)) {
  const local = join(out, to.replace(/^\/docs\/?/, ''));
  const target = to.endsWith('/') ? join(local, 'index.html') : local;
  if (!existsSync(target)) missing.push(`${from} -> ${to}`);
  if (has(from)) continue;
  stub(from, `${base}${to.slice(1)}`);
  oldStubs++;
}
if (missing.length) {
  console.error(`build-docs: docs-redirects.json points at pages the docs site does not have:\n  ${missing.join('\n  ')}`);
  process.exit(1);
}
console.log(`build-docs: ${htmlFiles(out).length - pageStubs - oldStubs} pages in dist/docs, ${pageStubs} extensionless stubs, ${oldStubs} old-URL stubs`);
