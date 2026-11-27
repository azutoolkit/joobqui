// The home page prints measured figures. Each one is a cell of the published benchmarks page
// (docs/site/operate/scale/benchmarks.md), so the site cannot show a number the documentation does not back.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const page = readFileSync(new URL('../../docs/site/operate/scale/benchmarks.md', import.meta.url), 'utf8');
const data = readFileSync(new URL('../src/data/benchmarks.ts', import.meta.url), 'utf8');
// One row of the "One server instance" table, as cells.
const section = page.slice(page.indexOf('### One server instance'), page.indexOf('### Two server instances'));
const rows = section
  .split('\n')
  .filter((line) => /^\| [A-Z]/.test(line) && !line.startsWith('| Worker'))
  .map((line) => line.split('|').slice(1, -1).map((cell) => cell.trim()));
const row = (worker, processes) => rows.find((r) => r[0] === worker && r[1] === String(processes));
const median = (cell) => cell.replace(/\s*\(.*\)$/, '');

const figures = [...data.matchAll(/\{ id: '([\w-]+)',[\s\S]*?value: '([^']+)'/g)].map((m) => ({ id: m[1], value: m[2] }));
const figure = (id) => figures.find((f) => f.id === id)?.value;

test('the table of the benchmarks page is read', () => {
  assert.equal(rows.length, 15);
  assert.ok(row('Crystal, direct Redis', 4) && row('Go', 4));
});

test('the Crystal throughput is the drain rate of four processes on Redis', () => {
  assert.equal(figure('crystal-drain'), median(row('Crystal, direct Redis', 4)[2]));
});

test('the gateway throughput is the best SDK drain rate of the table', () => {
  const sdk = rows.filter((r) => r[0] !== 'Crystal, direct Redis');
  const best = sdk.reduce((a, b) => (Number(median(b[2]).replace(/,/g, '')) > Number(median(a[2]).replace(/,/g, '')) ? b : a));
  assert.equal(figure('gateway-drain'), median(best[2]));
  assert.match(data, new RegExp(`${best[0]} workers, ${best[1]} processes`));
});

test('the gateway p99 is the range of the SDK rows', () => {
  const p99 = rows.filter((r) => r[0] !== 'Crystal, direct Redis').map((r) => Number(r[5]));
  assert.equal(figure('gateway-p99'), `${Math.min(...p99)}–${Math.max(...p99)}`);
});

test('the caption says what the page says about the machine', () => {
  assert.match(page, /4 cores/);
  assert.match(page, /No-op handlers/);
  assert.match(page, /3 runs per configuration/);
  assert.match(data, /4-core/);
  assert.match(data, /no-op handlers/);
  assert.match(data, /median of 3 runs/);
});

test('the site does not call the results reproducible while the harness is unpublished', () => {
  assert.match(page, /harness is not published/);
  assert.doesNotMatch(data, /reproducib/i);
});
