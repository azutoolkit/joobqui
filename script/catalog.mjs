// The pricing catalog's tool: `node script/catalog.mjs validate` checks catalog/pricing.json (the one place plans, prices,
// Stripe lookup keys and limits are written; website, console and docs read it).
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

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
    if (typeof key !== 'string' || !key.startsWith(`${tier}_`)) errors.push(`${at}: lookup_key must be a string starting with ${tier}_`);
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
  return [...priceErrors(tier, tier, spec.prices, seen), ...limitErrors(tier, spec.limits), ...extraErrors(tier, spec, seen)];
}

/** Returns the list of problems (empty when valid), for any input. */
export function validate(catalog) {
  const tiers = isObject(catalog?.tiers) ? Object.entries(catalog.tiers) : [];
  if (tiers.length === 0) return ['tiers: at least one tier is required'];
  const seen = new Set();
  return tiers.flatMap(([tier, spec]) => tierErrors(tier, spec, seen));
}

function main(command) {
  if (command !== 'validate') {
    console.error('usage: node script/catalog.mjs validate');
    return 2;
  }
  try {
    const problems = validate(JSON.parse(readFileSync(new URL('../catalog/pricing.json', import.meta.url), 'utf8')));
    problems.forEach((p) => console.error(`catalog: ${p}`));
    return problems.length === 0 ? 0 : 1;
  } catch (error) {
    console.error(`catalog: ${error.message}`);
    return 1;
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exit(main(process.argv[2]));
