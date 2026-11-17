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
  assert.match(note, /`Report` in \.NET/);
});

// The Features rows (featureShowcase in showcase.ts) and the regions their tabs are cut from.
const features = showcase.slice(showcase.indexOf('export const featureShowcase'), showcase.indexOf('export const workflowShowcase'));
const SHOWN = [...features.matchAll(/regionTabs\(\['([\w-]+)'\]/g)].map((m) => m[1]);

test('the Features rows show every language, not a chosen few', () => {
  assert.deepEqual(SHOWN, ['job-sealed', 'job-retry', 'job-delay', 'rate-limit', 'batch']);
  assert.doesNotMatch(features, /regionTabs\([^\n]*,\s*\[[^\]]*\]\s*\)/, 'a row still passes a list of languages');
  for (const name of SHOWN) {
    const without = SOURCES.filter((s) => regionOf(s.conformance, name) === null).map((s) => s.id);
    // Crystal runs Pro batches and rate limits on the shards, not through the gateway: the row says so instead.
    assert.deepEqual(without, ['batch', 'rate-limit'].includes(name) ? ['crystal'] : [], name);
  }
  assert.match(features, /JoobQPro::Batch/);
  assert.match(features, /JoobQPro::RateLimiter/);
});

test('every sample the Features rows show calls report', () => {
  for (const name of SHOWN) {
    for (const source of SOURCES) {
      const code = regionOf(source.conformance, name);
      if (code !== null) assert.match(code, /\breport\(/i, `${source.id} ${name}`);
    }
  }
});

// The Workflows page's rows (workflowShowcase): every language declares each of them.
const workflows = showcase.slice(showcase.indexOf('export const workflowShowcase'));
const WF_SHOWN = [...workflows.matchAll(/regionTabs\(\[([^\]]+)\]/g)].flatMap((m) => m[1].match(/[\w-]+/g));

test('the Workflows rows show every language', () => {
  assert.deepEqual(WF_SHOWN, ['wf-steps', 'wf-parallel', 'wf-signal', 'wf-timer', 'wf-saga']);
  for (const name of WF_SHOWN) {
    assert.deepEqual(SOURCES.filter((s) => regionOf(s.conformance, name) === null).map((s) => s.id), [], name);
  }
});

test('every screenshot a showcase row names is one the Shot component copies', () => {
  const shot = readFileSync(new URL('../src/components/Shot.astro', import.meta.url), 'utf8');
  const copied = shot.match(/screenshots\/\{([^}]+)\}-\*\.webp/)[1].split(',');
  const named = [...showcase.matchAll(/shot: \{ name: '([\w-]+)'/g)].map((m) => m[1]);
  assert.ok(named.length >= 9);
  for (const name of named) assert.ok(copied.includes(name), name);
});
