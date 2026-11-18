// Checks the error-code pages of the built site (dist/, after `astro build`): every code of errors/codes.json has its
// page at the address JoobQ prints (/errors/<code>) showing its title, the index and the sitemap list it, and the 404
// page that an unknown code gets exists. It runs in `pnpm build`, so a site that would leave a printed address without
// a page is never deployed. Exits 1 on a failure.
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { errorCodes } from '../src/lib/errors.mjs';

const dist = join(dirname(fileURLToPath(import.meta.url)), '..', 'dist');
const read = (...parts) => (existsSync(join(dist, ...parts)) ? readFileSync(join(dist, ...parts), 'utf8') : null);
const escaped = (text) => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');
const failures = [];

const index = read('errors', 'index.html');
const sitemap = read('sitemap.xml');
if (!index) failures.push('no dist/errors/index.html; run `astro build` first');
if (!sitemap) failures.push('no dist/sitemap.xml');
if (!read('404.html')) failures.push('no dist/404.html for unknown codes');
for (const error of errorCodes) {
  const page = read('errors', error.code, 'index.html');
  if (!page) failures.push(`${error.code} has no page`);
  else if (!page.includes(escaped(error.title))) failures.push(`${error.code}: its page does not show its title`);
  if (index && !index.includes(`/errors/${error.code}"`)) failures.push(`${error.code} is not in the index`);
  if (sitemap && !sitemap.includes(`/errors/${error.code}</loc>`)) failures.push(`${error.code} is not in the sitemap`);
}
if (failures.length) {
  for (const failure of failures) console.error(`check-errors: ${failure}`);
  process.exit(1);
}
console.log(`check-errors: ${errorCodes.length} error codes, each with its page, in the index and in the sitemap`);
