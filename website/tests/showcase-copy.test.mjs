// The Features page shows code cut from the conformance workers, which call the suite's `report` helper. The page
// must say what that call is, and the sentence must stay true: the samples it shows really contain it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { SOURCES, regionOf } from '../src/lib/samples.mjs';

const showcase = readFileSync(new URL('../src/data/showcase.ts', import.meta.url), 'utf8');
const note = showcase.match(/export const featureShowcase = \{[\s\S]*?\n  note: '([^']*)'/)?.[1] ?? '';

test('the Features page says what the report calls in its samples are', () => {
  assert.match(note, /`report`/);
  assert.match(note, /test suite/);
});

// The regions the Features rows show, with their languages (featureShowcase.rows in showcase.ts).
const SHOWN = [...showcase.matchAll(/regionTabs\(\['([\w-]+)'\],[^\n]*\[([^\]]+)\]\),/g)].map((m) => [m[1], m[2].match(/\w+/g)]);

test('every sample the Features rows show calls report', () => {
  assert.ok(SHOWN.length >= 4, 'the rows of showcase.ts were not found');
  for (const [name, ids] of SHOWN) {
    for (const id of ids) {
      const source = SOURCES.find((s) => s.id === id);
      assert.match(regionOf(source.conformance, name), /\breport\(/, `${id} ${name}`);
    }
  }
});
