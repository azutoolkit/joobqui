// The arithmetic behind the pricing page's savings calculator. It uses only what the visitor enters plus the catalog price,
// and it assumes no consolidation unless the visitor enters one (containers after = containers before when left empty).
// All money is whole cents (integers), never floating point; impossible input throws RangeError, unusable text parses to null.
const MAX_CENTS = 10_000_000_000; // $100,000,000
const MAX_COUNT = 100_000;
/** The largest figure `roi` reports; past it the result is `{ tooLarge: true }` (no figures), so nothing overflows. */
export const MAX_RESULT_CENTS = Number.MAX_SAFE_INTEGER;

/** "85" -> 8500, "1,200" -> 120000, "$1.005" -> 101 (half up). Anything that is not a usable amount -> null. */
export function parseAmount(text) {
  const match = /^(\d+)(?:\.(\d+))?$/.exec(String(text).trim().replace(/^\$/, '').trim().replace(/,/g, ''));
  if (!match) return null;
  const [, dollars, fraction = ''] = match;
  const digits = fraction.padEnd(3, '0');
  const cents = Number(dollars) * 100 + Number(digits.slice(0, 2)) + (digits[2] >= '5' ? 1 : 0);
  return Number.isSafeInteger(cents) && cents <= MAX_CENTS ? cents : null;
}

/** A whole, non-negative count up to 100,000, else null. */
export function parseCount(text) {
  const trimmed = String(text).trim();
  if (!/^\d+$/.test(trimmed)) return null;
  const n = Number(trimmed);
  return n <= MAX_COUNT ? n : null;
}

const assertPrice = (name, cents) => {
  if (!Number.isSafeInteger(cents) || cents <= 0) throw new RangeError(`${name} is not a positive whole number of cents: ${cents}`);
};

/**
 * Monthly figures in cents for what the visitor entered; null when there is nothing to compare, and `{ tooLarge: true }`
 * (no figures) when any figure would pass MAX_RESULT_CENTS. `net` is positive when moving to JoobQ saves money;
 * `netYearly` is the same over twelve months at the billed price.
 */
export function roi({ licenceCents, containers, containerCents, containersAfter, billing }, { monthlyCents, yearlyCents }) {
  assertPrice('monthlyCents', monthlyCents);
  assertPrice('yearlyCents', yearlyCents);
  if (billing !== 'monthly' && billing !== 'yearly') throw new RangeError(`unknown billing: ${billing}`);
  const hasCompute = containers !== null && containerCents !== null;
  if (licenceCents === null && !hasCompute) return null;

  const licenceSaved = licenceCents ?? 0;
  const computeBefore = hasCompute ? containers * containerCents : 0;
  const computeAfter = hasCompute ? (containersAfter ?? containers) * containerCents : 0;
  const computeSaved = computeBefore - computeAfter;
  const yearly = billing === 'yearly';
  const joobqCost = yearly ? Math.round(yearlyCents / 12) : monthlyCents;
  const net = licenceSaved + computeSaved - joobqCost;
  const netYearly = 12 * (licenceSaved + computeSaved) - (yearly ? yearlyCents : 12 * monthlyCents);
  const figures = { licenceSaved, computeBefore, computeAfter, computeSaved, joobqCost, net, netYearly };
  // Checked on every figure plus the yearly gross, the largest intermediate (12 * savings).
  const checked = [...Object.values(figures), 12 * (licenceSaved + computeSaved)];
  if (checked.some((cents) => Math.abs(cents) > MAX_RESULT_CENTS)) return { tooLarge: /** @type {const} */ (true) };
  return { tooLarge: /** @type {const} */ (false), ...figures };
}

const dollars = (cents) => {
  const rest = cents % 100;
  return `$${String(Math.floor(cents / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, ',')}${rest ? `.${String(rest).padStart(2, '0')}` : ''}`;
};

/** The absolute amount and whether it is a saving, a cost or even. */
export function formatNet(cents) {
  if (!Number.isSafeInteger(cents)) throw new RangeError(`not a whole number of cents: ${cents}`);
  return { text: dollars(Math.abs(cents)), tone: cents > 0 ? 'saving' : cents < 0 ? 'cost' : 'even' };
}
