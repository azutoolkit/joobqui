import assert from 'node:assert/strict';
import { test } from 'node:test';
import { pricingGrid } from '../src/lib/pricing-grid.mjs';

const columnsAt = (grid) => [...grid.matchAll(/(?:(md|lg|xl):)?grid-cols-(\d)/g)].map(([, breakpoint, n]) => ({ breakpoint: breakpoint ?? 'base', n: Number(n) }));

test('three plans stack, then sit in one row of three', () => {
  assert.deepEqual(pricingGrid(3), { grid: 'grid-cols-1 lg:grid-cols-3', lift: 'lg:-translate-y-3' });
});

test('two plans pair up from md, four go 2 then 4', () => {
  assert.equal(pricingGrid(2).grid, 'grid-cols-1 md:grid-cols-2');
  assert.equal(pricingGrid(4).grid, 'grid-cols-1 md:grid-cols-2 xl:grid-cols-4');
  assert.equal(pricingGrid(4).lift, 'xl:-translate-y-3');
});

test('a single plan, or a count that does not split evenly, stays one column and is never lifted', () => {
  for (const count of [1, 5, 7]) assert.deepEqual(pricingGrid(count), { grid: 'grid-cols-1', lift: '' });
});

test('no breakpoint has more columns than plans, an empty column or an orphan card', () => {
  for (let count = 1; count <= 12; count += 1) {
    for (const { n } of columnsAt(pricingGrid(count).grid)) {
      assert.ok(n <= count && count % n === 0, `${count} plans in ${n} columns`);
    }
  }
});

test('the highlighted card is lifted only where all plans share one row', () => {
  for (let count = 1; count <= 12; count += 1) {
    const { grid, lift } = pricingGrid(count);
    const oneRow = columnsAt(grid).find(({ breakpoint, n }) => breakpoint !== 'base' && n === count);
    assert.equal(lift, oneRow ? `${oneRow.breakpoint}:-translate-y-3` : '', `${count} plans`);
  }
});
