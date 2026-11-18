// Checks the announcement banner of the built site (dist/, after `astro build`): when it is on, the version it
// shows is the `version:` of the repository's shard.yml, the number the server and every SDK carry. It runs in
// `pnpm build`, so a site that would announce another version is never deployed. Exits 1 on a failure.
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { shardVersion } from '../src/lib/versions.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const page = join(root, 'dist', 'index.html');
if (!existsSync(page)) {
  console.error('check-banner: no dist/index.html; run `astro build` first');
  process.exit(1);
}

const expected = `v${shardVersion(readFileSync(join(root, '..', 'shard.yml'), 'utf8'))}`;
const banner = readFileSync(page, 'utf8').match(/<a[^>]*class="announce [\s\S]*?<\/a>/)?.[0];
if (!banner) {
  console.log('check-banner: the announcement is off');
  process.exit(0);
}
const shown = [...banner.matchAll(/<span class="version-tag[^"]*"[^>]*>([^<]*)<\/span>/g)].map((m) => m[1]);
const text = banner.replace(/<[^>]*>/g, '');
const stray = text.replace(new RegExp(shown.map((s) => s.replaceAll('.', '\\.')).join('|') || '$^', 'g'), '').match(/\bv?\d+\.\d+\.\d+\b/);
if (/\bSDKs?\b/.test(text) && !shown.includes(expected)) {
  console.error(`check-banner: the banner shows ${shown.join(', ') || 'no version'}; shard.yml says ${expected}`);
  process.exit(1);
}
if (stray) {
  console.error(`check-banner: the banner has a version typed by hand: ${stray[0]}`);
  process.exit(1);
}
console.log(`check-banner: the banner shows ${shown.join(', ') || 'no version'} (shard.yml: ${expected})`);
