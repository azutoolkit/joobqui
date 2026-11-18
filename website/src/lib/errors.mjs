// The error codes JoobQ, the server and the SDKs print (JQ-101 and the like), read at build time from the repository's
// registry, errors/codes.json, so a new code gets its page with no edit here. JoobQ prints each code's address
// (https://joobq.io/errors/<code>): the site must have a page for every one. A registry that cannot be read, or that
// breaks its own rules, fails the build. Fields this file does not know are ignored. (A .mjs file, like versions.mjs.)
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

/** Where JoobQ's printed addresses point: the bare domain, which redirects to the site's own. */
export const ADDRESS = 'https://joobq.io/errors/';

/** What each layer is called on the pages, in the order the index lists them. */
export const LAYERS = [
  { id: 'joobq', name: 'JoobQ', what: 'The open-source queue library' },
  { id: 'pro', name: 'JoobQ Pro', what: 'Workflows, batches and the other Pro features' },
  { id: 'api', name: 'Server and console', what: 'The JoobQUI server: its API, the SDK gateway and the console' },
  { id: 'sdk', name: 'SDKs', what: 'The worker SDKs' },
];

function registryFile() {
  let dir = resolve(process.cwd());
  for (let i = 0; i < 6; i++) {
    const file = join(dir, 'errors', 'codes.json');
    if (existsSync(file) && existsSync(join(dir, 'shard.yml'))) return file;
    dir = dirname(dir);
  }
  throw new Error('errors: errors/codes.json not found at or above ' + process.cwd());
}

const number = (code) => Number(code.slice(3));

/**
 * The codes of a registry document, checked. Throws on anything the pages could not show truthfully.
 * @param {unknown} document the parsed errors/codes.json
 * @returns {{ code: string, title: string, summary: string, fix: string, layer: string, since: string, apiCode: string | null, retired: boolean }[]}
 */
export function readCodes(document) {
  const doc = /** @type {any} */ (document);
  if (!doc || doc.format !== 1 || !Array.isArray(doc.codes) || !doc.ranges) throw new Error('errors: codes.json is not a format 1 registry');
  const seen = new Set();
  return doc.codes.map((entry) => {
    const { code, title, summary, fix, url, layer, since } = entry;
    if (typeof code !== 'string' || !/^JQ-\d{3,4}$/.test(code)) throw new Error(`errors: "${code}" is not a code`);
    if (seen.has(code)) throw new Error(`errors: ${code} is listed twice`);
    seen.add(code);
    for (const [name, value] of Object.entries({ title, summary, fix, since })) {
      if (typeof value !== 'string' || !value.trim()) throw new Error(`errors: ${code} has no ${name}`);
    }
    if (url !== ADDRESS + code) throw new Error(`errors: ${code} points to ${url}, not ${ADDRESS}${code}`);
    const ranges = doc.ranges[layer];
    if (!LAYERS.some((l) => l.id === layer) || !Array.isArray(ranges)) throw new Error(`errors: ${code} has an unknown layer "${layer}"`);
    if (!ranges.some(([from, to]) => number(code) >= number(from) && number(code) <= number(to) && code.length === from.length)) {
      throw new Error(`errors: ${code} is outside the ${layer} range`);
    }
    return { code, title, summary, fix, layer, since, apiCode: typeof entry.api_code === 'string' ? entry.api_code : null, retired: Boolean(entry.retired) };
  });
}

export const errorCodes = readCodes(JSON.parse(readFileSync(registryFile(), 'utf8')));
