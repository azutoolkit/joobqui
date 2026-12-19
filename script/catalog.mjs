// The pricing catalog's tool. Nothing is sold: JoobQ, JoobQ Pro and JoobQUI are free. catalog/pricing.json is frozen
// and stays for one reader only: the legal texts (website/src/legal/*.md) still print its amounts and deployment limits
// as {{priceProMonthly}}-style tokens, which website/src/legal/legal-config.mjs fills from the generated copy
// (website/src/data/catalog.generated.mjs) through website/src/lib/pricing-facts.mjs, and the website build stops on a
// token it cannot fill. The docs build imports legal-config.mjs too (docs/site/.vitepress/config.mts). No page, card or
// doc reads a price from here any more. When the legal texts stop quoting prices, delete the catalog, this tool, its
// test, the generated copy and pricing-facts.mjs together.
//   validate  checks the shape of catalog/pricing.json
//   generate  rewrites the generated copy
//   check     (CI, script/docs-check) fails when the copy is stale, when a file of the repository types one of the
//             catalog's amounts, or when a price marker is left in a doc (nothing fills them any more)
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { pricingFacts } from '../website/src/lib/pricing-facts.mjs';

const INTERVALS = ['monthly', 'yearly'];
const isObject = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const positiveInt = (n) => Number.isSafeInteger(n) && n > 0;

function priceErrors(where, tier, prices, seen) {
  if (!isObject(prices) || Object.keys(prices).length === 0) return [`${where}: prices is required`];
  const errors = [];
  for (const [interval, price] of Object.entries(prices)) {
    const at = `${where}.${interval}`;
    if (!INTERVALS.includes(interval)) errors.push(`${at}: interval must be monthly or yearly`);
    if (!positiveInt(price?.cents)) errors.push(`${at}: cents must be a positive integer`);
    const key = price?.lookup_key;
    if (typeof key !== 'string' || !key.startsWith(`${tier}_`) || !/^[a-z0-9_]+$/.test(key)) errors.push(`${at}: lookup_key must be lower-case letters, digits and _, starting with ${tier}_`);
    else if (seen.has(key)) errors.push(`${at}: lookup_key ${key} is used twice`);
    else seen.add(key);
  }
  const { monthly, yearly } = prices;
  if (monthly && yearly && yearly.cents >= monthly.cents * 12) errors.push(`${where}: yearly must cost less than 12 x monthly`);
  return errors;
}

function limitErrors(tier, limits) {
  if (!isObject(limits)) return [`${tier}: limits is required`];
  const errors = [];
  if (limits.seats !== 'unlimited' && !positiveInt(limits.seats)) errors.push(`${tier}.limits: seats must be "unlimited" or a positive integer`);
  if (!positiveInt(limits.deployments)) errors.push(`${tier}.limits: deployments must be a positive integer`);
  if (typeof limits.sso !== 'boolean') errors.push(`${tier}.limits: sso must be true or false`);
  return errors;
}

function extraErrors(tier, spec, seen) {
  const extra = spec.extra_deployment;
  if (extra === undefined) return [];
  if (!isObject(extra)) return [`${tier}.extra_deployment: must be an object`];
  const errors = priceErrors(`${tier}.extra_deployment`, tier, extra.prices, seen);
  for (const interval of Object.keys(isObject(extra.prices) ? extra.prices : {})) {
    if (!spec.prices?.[interval]) errors.push(`${tier}.extra_deployment.${interval}: the tier sells no ${interval} plan`);
  }
  if (extra.max !== null && !positiveInt(extra.max)) errors.push(`${tier}.extra_deployment: max must be null or a positive integer`);
  return errors;
}

function tierErrors(tier, spec, seen) {
  if (!isObject(spec)) return [`${tier}: must be an object`];
  const own = [];
  if (typeof spec.name !== 'string' || spec.name === '') own.push(`${tier}: name is required`);
  if (typeof spec.self_serve !== 'boolean') own.push(`${tier}: self_serve must be true or false`);
  return [...own, ...priceErrors(tier, tier, spec.prices, seen), ...limitErrors(tier, spec.limits), ...extraErrors(tier, spec, seen)];
}

/** Returns the list of problems (empty when valid), for any input. */
export function validate(catalog) {
  const tiers = isObject(catalog?.tiers) ? Object.entries(catalog.tiers) : [];
  if (tiers.length === 0) return ['tiers: at least one tier is required'];
  const seen = new Set();
  const own = [];
  if (catalog.version !== 1) own.push('version: must be 1');
  if (catalog.currency !== 'USD') own.push('currency: must be USD');
  return [...own, ...tiers.flatMap(([tier, spec]) => tierErrors(tier, spec, seen))];
}

// CATALOG_ROOT points the tool at another checkout (the specs use a scratch directory).
const ROOT = process.env.CATALOG_ROOT ? pathToFileURL(`${process.env.CATALOG_ROOT}/`) : new URL('../', import.meta.url);
const read = (path) => readFileSync(new URL(path, ROOT), 'utf8');
// The one file derived from the catalog (committed; `check` fails on drift): the copy the website's legal config imports.
const TARGETS = [
  {
    path: 'website/src/data/catalog.generated.mjs',
    render: (catalog) => `// Generated from catalog/pricing.json by script/catalog.mjs generate. Do not edit.\nexport default ${JSON.stringify(catalog)};\n`,
  },
];

function current(path) {
  try {
    return read(path);
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

// Nothing is sold, so a catalog amount typed anywhere is a price the reader would take for current. The legal texts get
// theirs through tokens. Tests and specs pin the amounts on purpose and the generated file is the catalog itself, so
// both are exempt. Skipped: dependencies, build output, caches and tool
// folders by name (at any depth), and the catalog, the generated SDKs, the recorded golden specs and the vendored shards
// by path from the root. Other hidden folders (docs/site/.vitepress) are scanned.
const SKIPPED_NAMES = new Set(['node_modules', 'dist', 'cache', '.git', '.github', '.claude', '.factory', '.nuxt', '.output', '.astro', '.shards', '.code-review-graph']);
const SKIPPED_PATHS = new Set(['catalog/', 'sdks/', 'spec/', 'lib/', 'tools/lib/', 'public/ui/']);
const SCANNED = /\.(md|mdx|mjs|cjs|js|ts|mts|cts|tsx|vue|astro|cr|ecr|ya?ml|json|html|txt|css|toml|py|rb|go|rs|sh|j2)$/;
const EXEMPT = /\.(generated|test|spec)\.|(pnpm-lock\.yaml|package-lock\.json)$/;

function* filesUnder(dir) {
  for (const entry of readdirSync(new URL(dir, ROOT), { withFileTypes: true })) {
    const path = `${dir}${entry.name}`;
    if (SKIPPED_NAMES.has(entry.name) || SKIPPED_PATHS.has(`${path}/`)) continue;
    if (entry.isDirectory()) yield* filesUnder(`${path}/`);
    else if (SCANNED.test(entry.name) && !EXEMPT.test(entry.name)) yield path;
  }
}

// The comment pair that used to wrap a price `generate` filled in a doc. No doc quotes a price now, so one that is left
// would keep an amount nothing updates.
const MARKER = /<!--\/?price\b/;

function pricesIn(path, patterns) {
  let text;
  try {
    text = read(path);
  } catch (error) {
    return [`${path}: unreadable (${error.code ?? error.message}), so it was not checked for typed prices`];
  }
  return text.split('\n').flatMap((line, index) => [
    ...(MARKER.test(line) ? [`${path}:${index + 1}: price marker: nothing fills it any more, remove it and its amount`] : []),
    ...patterns.filter(([, pattern]) => pattern.test(line)).map(([amount]) => `${path}:${index + 1}: hand-typed price ${amount}: nothing is sold, remove it`),
  ]);
}

function typedPrices(catalog) {
  const amounts = Object.values(pricingFacts(catalog)).flatMap((tier) => Object.values(tier).filter((v) => typeof v === 'string' && v.startsWith('$')));
  const patterns = [...new Set(amounts)].map((amount) => [amount, new RegExp(`${amount.replace(/\$/g, '\\$')}(?!\\d|,\\d)`)]);
  return [...filesUnder('')].flatMap((path) => pricesIn(path, patterns));
}

function stale(catalog) {
  return TARGETS
    .filter(({ path, render }) => current(path) !== render(catalog))
    .map(({ path }) => `${path} is out of date: run node script/catalog.mjs generate`);
}

function run(command, catalog) {
  if (command === 'generate') {
    TARGETS.forEach(({ path, render }) => writeFileSync(new URL(path, ROOT), render(catalog)));
    return [];
  }
  return command === 'check' ? [...stale(catalog), ...typedPrices(catalog)] : [];
}

function main(command) {
  if (!['validate', 'generate', 'check'].includes(command)) {
    console.error('usage: node script/catalog.mjs validate|generate|check');
    return 2;
  }
  try {
    const catalog = JSON.parse(read('catalog/pricing.json'));
    const invalid = validate(catalog);
    const problems = invalid.length > 0 ? invalid : run(command, catalog);
    problems.forEach((p) => console.error(`catalog: ${p}`));
    return problems.length === 0 ? 0 : 1;
  } catch (error) {
    console.error(`catalog: ${error.message}`);
    return 1;
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exit(main(process.argv[2]));
