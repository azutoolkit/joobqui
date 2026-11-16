// Checks the simulator's model (the <script id="jq-model"> block of index.html) and prints the baseline figures.
//   node tools/breakeven-simulator/verify.mjs
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const here = new URL('.', import.meta.url);
const html = readFileSync(new URL('index.html', here), 'utf8');
const source = html.match(/<script id="jq-model">([\s\S]*?)<\/script>/)[1];
const scope = {};
new Function('globalThis', source).call(scope, scope);
const M = scope.JQModel;

const near = (a, b, tol, what) => assert.ok(Math.abs(a - b) <= tol, `${what}: ${a} vs ${b}`);
let checks = 0;
const check = (fn) => { fn(); checks++; };

// 1. The embedded prices are the catalog's.
const catalog = JSON.parse(readFileSync(new URL('../../catalog/pricing.json', here), 'utf8')).tiers;
check(() => assert.deepEqual(M.CATALOG, {
  pro: { monthly: catalog.pro.prices.monthly.cents, yearly: catalog.pro.prices.yearly.cents, extraMonthly: catalog.pro.extra_deployment.prices.monthly.cents,
    extraYearly: catalog.pro.extra_deployment.prices.yearly.cents, extraMax: catalog.pro.extra_deployment.max },
  enterprise: { yearly: catalog.enterprise.prices.yearly.cents },
}));

// 2. Every scenario: the waterfall reconciles, the gross-up inverts, whole logos reach the profit, break-even is zero.
const variants = {
  base: () => {},
  'zero churn': (s) => { s.churn = 0; },
  'all annual': (s) => { for (const k of M.TIERS) s.tiers[k].annualShare = 100; },
  'no annual': (s) => { s.annualOn = false; },
  'no buffer': (s) => { s.bufferPct = 0; },
  'merchant of record': (s) => { s.feePreset = 'mor'; s.feePct = M.FEES.mor.pct; s.feeFixed = M.FEES.mor.fixed; },
  'flat tax': (s) => { s.tax.mode = 'flat'; },
  'no s-corp': (s) => { s.tax.scorp = 'never'; },
  'joint filing, no QBI': (s) => { s.tax.filing = 'mfj'; s.tax.qbi = false; },
  'small target': (s) => { s.target = 3000; },
  'zero fixed': (s) => { s.fixed = []; s.marketing = 0; },
};
for (const preset of Object.keys(M.PRESETS)) for (const mode of ['A', 'B']) for (const [name, tweak] of Object.entries(variants)) {
  const s = M.preset(preset); s.mode = mode; tweak(s);
  const r = M.compute(s), at = `${preset}/${mode}/${name}`;
  check(() => {
    assert.ok(r.target.feasible, `${at}: feasible`);
    near(r.residual, 0, 0.005, `${at}: waterfall residual`);
    near(r.waterfall.reduce((a, w) => a + (w.key === 'owner' ? -w.v : w.v), 0), 0, 0.005, `${at}: waterfall sums to owner pay`);
    near(r.split.owner, s.target, 0.005, `${at}: owner pay is the target`);
    near(M.split(r.opNeeded, s).owner, s.target, 0.005, `${at}: gross-up inverts`);
    near(r.target.mrr - r.target.fees - r.target.cogs - r.target.fixed, r.opNeeded, 0.005, `${at}: MRR less costs is the profit`);
    assert.ok(r.target.whole.op >= r.opNeeded - 1e-6, `${at}: whole logos reach the profit`);
    assert.ok(r.target.whole.total <= Math.ceil(r.target.N) + M.TIERS.length, `${at}: whole logos stay next to the exact mix`);
    near(r.breakeven.mrr - r.breakeven.fees - r.breakeven.cogs - r.breakeven.fixed, 0, 0.005, `${at}: break-even profit is zero`);
    assert.ok(r.breakeven.whole.op >= -1e-6, `${at}: whole break-even logos cover costs`);
    if (mode === 'A') near(r.opNeeded, s.target / (1 - s.bufferPct / 100), 1e-6, `${at}: pre-tax profit`);
    if (name === 'zero churn') assert.equal(r.replacement, 0, `${at}: nothing to replace`);
    else assert.ok(r.replacement > 0, `${at}: replacement`);
    // The projection's cash identity, and customers never shrink without churn.
    let cum = s.startCash - M.sum(s.oneTime);
    for (const row of r.proj.rows) { cum += row.cash - row.feesCash - row.cogs - row.fixed - row.ownerPaid - row.taxPaid; near(row.cum, cum, 0.01, `${at}: cash month ${row.t}`); assert.ok(row.ownerPaid <= s.target + 1e-9); }
    if (name === 'zero churn') r.proj.rows.reduce((prev, row) => { assert.ok(row.customers >= prev - 1e-9, `${at}: customers grow`); return row.customers; }, 0);
  });
}

// 3. Tax functions against hand arithmetic (2026, single).
check(() => {
  assert.equal(M.progressive(50000, M.TAX.single.fed), 12400 * 0.10 + (50000 - 12400) * 0.12);
  assert.equal(M.soleProp(0, M.BASE.tax).total, 0);
  const P = 100000, t = { ...M.BASE.tax, qbi: false };
  const nse = P * 0.9235, se = nse * 0.153, before = P - se / 2 - 16100;
  const fed = 12400 * 0.10 + (50400 - 12400) * 0.12 + (before - 50400) * 0.22;
  const nj = 20000 * 0.014 + 15000 * 0.0175 + 5000 * 0.035 + 35000 * 0.05525 + (99000 - 75000) * 0.0637;
  const got = M.soleProp(P, t);
  near(got.payroll, se, 0.01, 'SE tax'); near(got.fed, fed, 0.01, 'federal'); near(got.nj, nj, 0.01, 'NJ');
  // Social Security stops at the wage base.
  near(M.soleProp(400000, t).payroll, 0.124 * M.TAX.ssWageBase + 0.029 * 369400 + 0.009 * (369400 - 200000), 0.01, 'SE tax above the wage base');
  // S-corp: salary + employer FICA + K-1 + overhead is the whole profit.
  const sc = M.sCorp(300000, M.BASE.tax);
  near(sc.salary + sc.payroll / 2 + sc.k1 + sc.overhead, 300000, 0.01, 'S-corp accounts for all profit');
  assert.ok(sc.total < M.soleProp(300000, M.BASE.tax).total, 'S-corp saves at 300k');
  assert.ok(M.sCorp(50000, M.BASE.tax).total > M.soleProp(50000, M.BASE.tax).total, 'S-corp costs at 50k');
});

// 4. Monotonic sanity: a higher price needs fewer logos, more churn never reaches the target sooner.
check(() => {
  const a = M.preset('license'), b = M.preset('license'); b.tiers.pro.mo *= 2; b.tiers.pro.yr *= 2;
  assert.ok(M.compute(b).target.whole.total < M.compute(a).target.whole.total);
  const slow = M.preset('enterprise'); slow.churn = 5;
  const fast = M.project(M.preset('enterprise'), 60).hit, late = M.project(slow, 60).hit;
  assert.ok(fast !== null && (late === null || late >= fast));
});

const usd = (v) => '$' + Math.round(v).toLocaleString('en-US');
console.log(`${checks} checks passed.\n`);
console.log('preset      mode      fixed/mo  BE MRR  BE logos  target MRR  ARR         logos  mix (pro/hosted/ent)  LLC profit/mo  replace/mo  BE month  target month (24 | 60)');
for (const preset of Object.keys(M.PRESETS)) for (const mode of ['A', 'B']) {
  const s = M.preset(preset); s.mode = mode;
  const r = M.compute(s), w = r.target.whole, hit60 = M.project(s, 60).hit;
  console.log([preset.padEnd(11), (mode === 'A' ? 'pre-tax' : 'after-tax').padEnd(9), usd(r.fixed).padEnd(9), usd(r.breakeven.mrr).padEnd(7), String(r.breakeven.whole.total).padEnd(9), usd(r.target.mrr).padEnd(11),
    usd(r.target.arr).padEnd(11), String(w.total).padEnd(6), `${w.counts.pro}/${w.counts.cloud}/${w.counts.ent}`.padEnd(21), usd(r.opNeeded).padEnd(14), r.replacement.toFixed(1).padEnd(11),
    String(r.proj.breakeven ?? '-').padEnd(9), `${r.proj.hit ?? '-'} | ${hit60 ?? '-'}`, mode === 'B' ? `(${r.tax.entity})` : ''].join(' '));
}
const s = M.preset('license'), r = M.compute(s);
console.log(`\nlicense/pre-tax: ARPA ${r.u.blend.arpa.toFixed(2)}, contribution ${r.u.blend.contrib.toFixed(2)}, one-time ${usd(r.oneTime)}, month-24 MRR ${usd(r.proj.rows[23].mrr)}, logos ${r.proj.rows[23].customers.toFixed(1)}, ceiling ${usd(r.plateau.mrr)}`);
console.log(`funnel (18 mo): wins ${r.funnel.wins.toFixed(1)}/mo, trials ${Math.round(r.funnel.trials)}/mo, visitors ${Math.round(r.funnel.visitors)}/mo; S-corp break-even profit ${usd(r.scorpBreakeven)}`);
for (const p of ['hybrid', 'enterprise']) { const x = M.compute(M.preset(p)); console.log(`${p}: ARPA ${x.u.blend.arpa.toFixed(2)}, month-24 MRR ${usd(x.proj.rows[23].mrr)}, logos ${x.proj.rows[23].customers.toFixed(1)}, funnel wins ${x.funnel.wins.toFixed(1)}/mo trials ${Math.round(x.funnel.trials)} visitors ${Math.round(x.funnel.visitors)}`); }
