import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { pricingFacts } from '../website/src/lib/pricing-facts.mjs';
import { DOC_FILES, MARKER, validate } from './catalog.mjs';

const real = () => JSON.parse(readFileSync(new URL('../catalog/pricing.json', import.meta.url), 'utf8'));
const { pro, enterprise } = pricingFacts(real());
const errors = (mutate) => {
  const catalog = real();
  mutate(catalog);
  return validate(catalog);
};

test('the committed catalog is valid', () => assert.deepEqual(validate(real()), []));

test('it holds the five Stripe prices the portal sells', () => {
  const { tiers } = real();
  const keys = [
    ...Object.values(tiers).flatMap((t) => Object.values(t.prices).map((p) => p.lookup_key)),
    ...Object.values(tiers.pro.extra_deployment.prices).map((p) => p.lookup_key),
  ];
  assert.deepEqual(keys.sort(), ['enterprise_yearly', 'pro_extra_deployment_monthly', 'pro_extra_deployment_yearly', 'pro_monthly', 'pro_yearly']);
});

test('a missing lookup key is refused', () => {
  const found = errors((c) => delete c.tiers.pro.prices.monthly.lookup_key);
  assert.match(found.join('\n'), /pro\.monthly.*lookup_key/);
});

test('a lookup key used twice is refused', () => {
  const found = errors((c) => (c.tiers.pro.prices.yearly.lookup_key = 'pro_monthly'));
  assert.match(found.join('\n'), /pro_monthly.*twice/);
});

test('an amount that is not whole cents is refused', () => {
  const found = errors((c) => (c.tiers.pro.prices.monthly.cents = 79.5));
  assert.match(found.join('\n'), /pro\.monthly.*cents/);
});

test('a yearly price that does not beat twelve months is refused', () => {
  const found = errors((c) => (c.tiers.pro.prices.yearly.cents = 17500 * 12));
  assert.match(found.join('\n'), /pro.*yearly.*12/);
});

test('an add-on price for an interval the tier does not sell is refused', () => {
  const found = errors((c) => delete c.tiers.pro.prices.yearly);
  assert.match(found.join('\n'), /extra_deployment.*yearly/);
});

test('the extra-deployment cap is null or a positive integer', () => {
  assert.deepEqual(errors((c) => (c.tiers.pro.extra_deployment.max = null)), []);
  assert.deepEqual(errors((c) => (c.tiers.pro.extra_deployment.max = 3)), []);
  for (const bad of [0, -1, 1.5, '3']) assert.match(errors((c) => (c.tiers.pro.extra_deployment.max = bad)).join('\n'), /max/);
});

test('a malformed catalog is reported, never thrown', () => {
  for (const bad of [null, {}, { tiers: {} }, { tiers: { pro: null } }, { tiers: { pro: { prices: [] } } }]) {
    assert.ok(validate(bad).length > 0, JSON.stringify(bad));
  }
});

test('a tier needs prices and limits', () => {
  assert.match(errors((c) => delete c.tiers.pro.prices).join('\n'), /pro: prices is required/);
  assert.match(errors((c) => (c.tiers.pro.prices = {})).join('\n'), /pro: prices is required/);
  assert.match(errors((c) => delete c.tiers.pro.limits).join('\n'), /pro: limits is required/);
  assert.match(errors((c) => (c.tiers.pro.limits.deployments = 0)).join('\n'), /deployments/);
  assert.match(errors((c) => (c.tiers.pro.limits.sso = 'no')).join('\n'), /sso/);
});

test('the add-on yearly price must beat twelve months too', () => {
  const found = errors((c) => (c.tiers.pro.extra_deployment.prices.yearly.cents = 7500 * 12));
  assert.match(found.join('\n'), /extra_deployment.*12/);
});

test('a lookup key must start with its tier', () => {
  assert.match(errors((c) => (c.tiers.pro.prices.monthly.lookup_key = 'team_monthly')).join('\n'), /starting with pro_/);
});

test('the fields the consumers read are checked', () => {
  assert.match(errors((c) => (c.currency = 'usd')).join('\n'), /currency/);
  assert.match(errors((c) => (c.version = 2)).join('\n'), /version/);
  assert.match(errors((c) => delete c.tiers.pro.name).join('\n'), /pro: name/);
  assert.match(errors((c) => (c.tiers.pro.self_serve = 'yes')).join('\n'), /pro: self_serve/);
  assert.match(errors((c) => (c.tiers.pro.prices.monthly.lookup_key = 'pro_ monthly')).join('\n'), /lookup_key/);
});

const run = (arg) => spawnSync(process.execPath, [new URL('./catalog.mjs', import.meta.url).pathname, arg], { encoding: 'utf8' });

test('the command line exits 0 on the committed catalog, 2 on an unknown command', () => {
  assert.equal(run('validate').status, 0);
  assert.equal(run('nope').status, 2);
});

test('check passes when the generated copies match the catalog', () => assert.equal(run('check').status, 0));

test('a tier name with regular-expression characters is reported, never thrown', () => {
  assert.doesNotThrow(() => errors((c) => (c.tiers['pro('] = c.tiers.pro)));
});

// A scratch repository root (CATALOG_ROOT) holding a copy of the catalog, changed by `mutate`.
function scratchRoot(t, mutate = () => {}) {
  const root = mkdtempSync(join(tmpdir(), 'catalog-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(root, 'catalog'));
  mkdirSync(join(root, 'website/src/data'), { recursive: true });
  mkdirSync(join(root, 'frontend/console/utils'), { recursive: true });
  for (const doc of DOC_FILES) {
    mkdirSync(dirname(join(root, doc)), { recursive: true });
    writeFileSync(join(root, doc), 'Pro is <!--price:pro.monthly-->$1<!--/price--> a month.\n');
  }
  const catalog = real();
  mutate(catalog);
  writeFileSync(join(root, 'catalog/pricing.json'), JSON.stringify(catalog));
  return { root, generated: join(root, 'website/src/data/catalog.generated.mjs') };
}
const runIn = (root, arg) => spawnSync(process.execPath, [fileURLToPath(new URL('./catalog.mjs', import.meta.url)), arg], { encoding: 'utf8', env: { ...process.env, CATALOG_ROOT: root } });

test('generate writes nothing for an invalid catalog', (t) => {
  const { root, generated } = scratchRoot(t, (c) => (c.currency = 'usd'));
  assert.equal(runIn(root, 'generate').status, 1);
  assert.equal(existsSync(generated), false);
});

test('generate fills the price markers in the docs, check names a doc whose marker is stale, an unknown marker is refused', (t) => {
  const { root } = scratchRoot(t);
  const doc = join(root, DOC_FILES[0]);
  assert.equal(runIn(root, 'generate').status, 0);
  assert.equal(readFileSync(doc, 'utf8'), 'Pro is <!--price:pro.monthly-->$149<!--/price--> a month.\n');
  writeFileSync(doc, 'Pro is <!--price:pro.monthly-->$80<!--/price--> a month.\n');
  const stale = runIn(root, 'check');
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, new RegExp(`${DOC_FILES[0]} is out of date`));
});

test('generate refuses unknown or unpaired markers and a missing doc, and writes nothing then', (t) => {
  const { root } = scratchRoot(t);
  const [first, second] = DOC_FILES.map((doc) => join(root, doc));
  const old = 'Pro is <!--price:pro.monthly-->$80<!--/price--> a month.\n';
  writeFileSync(first, old);
  for (const [bad, message] of [['<!--price:pro.nope-->$1<!--/price-->\n', /unknown price marker/], ['<!--price:pro.monthly-->$1\n', /unpaired/], ['<!--price:pro-monthly-->$1<!--/price-->\n', /unpaired/]]) {
    writeFileSync(second, bad);
    const result = runIn(root, 'generate');
    assert.equal(result.status, 1);
    assert.match(result.stderr, message);
    assert.equal(readFileSync(first, 'utf8'), old);
  }
  rmSync(second);
  assert.match(runIn(root, 'generate').stderr, /is missing/);
  assert.equal(readFileSync(first, 'utf8'), old);
});

test('the docs type no catalog price outside a marker', () => {
  const amounts = [pro.monthly, pro.yearly, pro.extraMonthly, pro.extraYearly, enterprise.monthlyEquivalent, enterprise.yearly];
  for (const doc of DOC_FILES) {
    const text = readFileSync(new URL(`../${doc}`, import.meta.url), 'utf8').replace(MARKER, '');
    for (const amount of amounts) assert.doesNotMatch(text, new RegExp(`${amount.replace(/[$]/g, '\\$')}(?!\\d|,\\d)`), `${doc} types ${amount}`);
  }
});

test('check refuses a price typed outside the catalog, its markers and the tests', (t) => {
  const { root } = scratchRoot(t);
  assert.equal(runIn(root, 'generate').status, 0);
  mkdirSync(join(root, 'src/web'), { recursive: true });
  mkdirSync(join(root, 'node_modules/x'), { recursive: true });
  writeFileSync(join(root, 'README.md'), 'ok\nPro costs $149 a month.\n');
  writeFileSync(join(root, 'src/web/page.test.mjs'), "expect('$149')\n");
  writeFileSync(join(root, 'node_modules/x/readme.md'), '$149\n');
  writeFileSync(join(root, 'notes.md'), 'big $1,490 and $9,000 and <!--price:pro.monthly-->$149<!--/price-->\n');
  const result = runIn(root, 'check');
  assert.equal(result.status, 1);
  assert.match(result.stderr, /README\.md:2: hand-typed price \$149/);
  assert.match(result.stderr, /notes\.md:1: hand-typed price \$1,490/);
  assert.match(result.stderr, /notes\.md:1: hand-typed price \$9,000/);
  assert.doesNotMatch(result.stderr, /page\.test|node_modules/);
  assert.doesNotMatch(result.stderr, /notes\.md:1: hand-typed price \$149(?!\d)/);
});

test('the guard reads hidden config folders and nested lib folders, skips build output, and reports an unreadable file without losing the rest', (t) => {
  const { root } = scratchRoot(t);
  assert.equal(runIn(root, 'generate').status, 0);
  const put = (path, text) => {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
  };
  put('docs/site/.vitepress/config.mts', "export const price = '$149'\n");
  put('website/src/lib/page.mjs', "export const price = '$75'\n");
  put('lib/vendored/README.md', '$149\n');
  put('docs/site/.vitepress/cache/deps.json', '"$149"\n');
  put('README.md', 'Pro $1,490\n');
  symlinkSync(join(root, 'missing'), join(root, 'broken.md'));
  const result = runIn(root, 'check');
  assert.equal(result.status, 1);
  assert.match(result.stderr, /docs\/site\/\.vitepress\/config\.mts:1: hand-typed price \$149/);
  assert.match(result.stderr, /website\/src\/lib\/page\.mjs:1: hand-typed price \$75/);
  assert.match(result.stderr, /README\.md:1: hand-typed price \$1,490/);
  assert.match(result.stderr, /broken\.md: unreadable/);
  assert.doesNotMatch(result.stderr, /lib\/vendored|cache\/deps/);
});

test('check fails when a generated copy is missing or stale, and passes after generate', (t) => {
  const { root, generated } = scratchRoot(t);
  assert.equal(runIn(root, 'check').status, 1);
  assert.equal(runIn(root, 'generate').status, 0);
  assert.equal(runIn(root, 'check').status, 0);
  writeFileSync(generated, `${readFileSync(generated, 'utf8')}// edited\n`);
  assert.equal(runIn(root, 'check').status, 1);
});
