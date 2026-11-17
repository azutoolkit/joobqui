import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { TAX_2025, bracketTax, afterTax } = require("../tax.js");
const cents = (x) => Math.round(x * 100) / 100;
const fed = () => TAX_2025.federal.brackets;
const llc = (p) => afterTax(p, { entity: "llc" });
const scorp = (p, salaryShare) => afterTax(p, { entity: "scorp", salaryShare });

test("bracketTax: zero, inside the first bracket, on a boundary, across three brackets", () => {
  assert.equal(bracketTax(0, fed()), 0);
  assert.equal(cents(bracketTax(10000, fed())), 1000); // 10% of 10000
  assert.equal(cents(bracketTax(11925, fed())), 1192.5); // 10% of 11925
  // 60000: 1192.5 + 12% of (48475-11925)=36550 -> 4386 + 22% of (60000-48475)=11525 -> 2535.5 = 8114
  assert.equal(cents(bracketTax(60000, fed())), 8114);
});

test("zero profit gives zeros; negative profit gives zeros and net = profit", () => {
  for (const o of [{ entity: "llc" }, { entity: "scorp", salaryShare: 0.4 }]) {
    const z = afterTax(0, o);
    for (const k of ["payroll", "federal", "nj", "total", "net"]) assert.ok(z[k] === 0, k);
    const n = afterTax(-5000, o);
    for (const k of ["payroll", "federal", "nj", "total"]) assert.ok(n[k] === 0, k);
    assert.equal(n.net, -5000);
  }
});

test("llc at 100000, to the cent", () => {
  // seBase 92350; ss .124*92350 = 11451.40; medicare .029*92350 = 2678.15; additional 0 -> payroll 14129.55
  // federal base: 100000 - 14129.55/2 - 15750 = 77185.225
  //   tax = 5578.5 (to 48475) + 22% of 28710.225 = 6316.2495 -> 11894.7495
  // nj: 280 + 262.5 + 175 + 5.525% of 35000 = 1933.75 (to 75000) -> 2651.25, + 6.37% of 25000 = 1592.5 -> 4243.75
  // total 30268.0495, net 69731.9505
  const r = llc(100000);
  assert.equal(cents(r.payroll), 14129.55);
  assert.equal(cents(r.federal), 11894.75);
  assert.equal(cents(r.nj), 4243.75);
  assert.equal(cents(r.total), 30268.05);
  assert.equal(cents(r.net), 69731.95);
});

test("scorp at 300000 with salaryShare 0.4, to the cent", () => {
  // wages 120000; employer 6.2% -> 7440 + 1.45% -> 1740 = 9180; employee 9180 (no additional) -> payroll 18360
  // federal on 300000 - 9180 - 15750 = 275070: 5578.5 + 12072.5 + 22548 + 17032 (to 250525) + 35% of 24545 = 8590.75
  //   -> 65821.75
  // nj on 290820: 2651.25 (to 75000) + 6.37% of 215820 = 13747.734 -> 16398.984
  // total 100580.734, net 199419.266
  const r = scorp(300000, 0.4);
  assert.equal(cents(r.payroll), 18360);
  assert.equal(cents(r.federal), 65821.75);
  assert.equal(cents(r.nj), 16398.98);
  assert.equal(cents(r.total), 100580.73);
  assert.equal(cents(r.net), 199419.27);
});

test("scorp: a full salary pays more payroll than 0.4, and 0.4 nets more than llc", () => {
  assert.ok(scorp(300000, 1).payroll > scorp(300000, 0.4).payroll);
  assert.ok(scorp(300000, 0.4).net > llc(300000).net);
});

test("net is monotonic in profit and total = payroll + federal + nj, net = profit - total", () => {
  for (const f of [llc, (p) => scorp(p, 0.4)]) {
    let prev = -Infinity;
    for (const p of [0, 20000, 60000, 100000, 300000, 600000]) {
      const r = f(p);
      assert.ok(r.net > prev, `net rises at ${p}`);
      assert.ok(Math.abs(r.total - (r.payroll + r.federal + r.nj)) < 1e-6);
      assert.ok(Math.abs(r.net - (p - r.total)) < 1e-6);
      prev = r.net;
    }
  }
});
