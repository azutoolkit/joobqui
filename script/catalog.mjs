// The pricing catalog's tool: `node script/catalog.mjs validate` checks catalog/pricing.json (the one place plans, prices,
// Stripe lookup keys and limits are written; website, console and docs read it).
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
// Files derived from the catalog for consumers that cannot read the repository root (committed; `check` fails on drift).
const TARGETS = [
  {
    path: 'website/src/data/catalog.generated.mjs',
    render: (catalog) => `// Generated from catalog/pricing.json by script/catalog.mjs generate. Do not edit.\nexport default ${JSON.stringify(catalog)};\n`,
  },
  {
    path: 'frontend/console/utils/catalog.generated.ts',
    render: (catalog) => `// Generated from catalog/pricing.json by script/catalog.mjs generate. Do not edit.\nexport const CATALOG = ${JSON.stringify(catalog)} as const\n`,
  },
];

// Docs that quote prices: a quoted price is `<!--price:pro.monthly-->$79<!--/price-->` (a path into pricingFacts), invisible
// when rendered; `generate` rewrites the text between the markers and `check` fails when one is stale.
export const DOC_FILES = [
  'OPERATIONS.md',
  'docs/site/licensing/manage.md',
  'docs/control-plane/portal/deployments.md',
  'docs/control-plane/go-live.md',
  'docs/control-plane/stripe-test-runbook.md',
  'docs/runbooks/stripe-billing-test-mode.md',
  'docs/control-plane/support-and-billing-runbook.md',
  'PLAN.md',
  'docs/strategy/25k-owner-draw-master-plan.md',
];
export const MARKER = /<!--price:([\w.]+)-->.*?<!--\/price-->/g;
const count = (pattern, text) => (text.match(pattern) ?? []).length;

function fillMarkers(path, text, catalog) {
  const pairs = count(MARKER, text);
  if (count(/<!--price:/g, text) !== pairs || count(/<!--\/price-->/g, text) !== pairs) throw new Error(`${path}: a price marker is unpaired or malformed`);
  const facts = pricingFacts(catalog);
  return text.replace(MARKER, (_, name) => {
    const price = name.split('.').reduce((node, key) => node?.[key], facts);
    if (typeof price !== 'string') throw new Error(`${path}: unknown price marker ${name}`);
    return `<!--price:${name}-->${price}<!--/price-->`;
  });
}

const DOC_TARGETS = DOC_FILES.map((path) => ({
  path,
  render: (catalog, current) => {
    if (current === null) throw new Error(`${path} is missing`);
    return fillMarkers(path, current, catalog);
  },
}));

function current(path) {
  try {
    return read(path);
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

const allTargets = () => [...TARGETS, ...DOC_TARGETS];

// A catalog price typed anywhere else is a second copy that can drift. Tests and specs pin the amounts on purpose and
// the generated files are the catalog itself, so both are exempt. Skipped: dependencies, build output, caches and tool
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

function pricesIn(path, patterns) {
  let text;
  try {
    text = read(path);
  } catch (error) {
    return [`${path}: unreadable (${error.code ?? error.message}), so it was not checked for typed prices`];
  }
  return text.replace(MARKER, '').split('\n').flatMap((line, index) =>
    patterns.filter(([, pattern]) => pattern.test(line)).map(([amount]) => `${path}:${index + 1}: hand-typed price ${amount}: take it from catalog/pricing.json`));
}

function typedPrices(catalog) {
  const amounts = Object.values(pricingFacts(catalog)).flatMap((tier) => Object.values(tier).filter((v) => typeof v === 'string' && v.startsWith('$')));
  const patterns = [...new Set(amounts)].map((amount) => [amount, new RegExp(`${amount.replace(/\$/g, '\\$')}(?!\\d|,\\d)`)]);
  return [...filesUnder('')].flatMap((path) => pricesIn(path, patterns));
}

function stale(catalog) {
  return allTargets()
    .filter(({ path, render }) => current(path) !== render(catalog, current(path)))
    .map(({ path }) => `${path} is out of date: run node script/catalog.mjs generate`);
}

function run(command, catalog) {
  if (command === 'generate') {
    const files = allTargets().map(({ path, render }) => [path, render(catalog, current(path))]);
    files.forEach(([path, text]) => writeFileSync(new URL(path, ROOT), text));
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
