// The error-code pages come from errors/codes.json: every address JoobQ prints must be a page the site builds.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { ADDRESS, LAYERS, errorCodes, readCodes } from '../src/lib/errors.mjs';

const registry = JSON.parse(readFileSync(new URL('../../errors/codes.json', import.meta.url), 'utf8'));
const entry = (over = {}) => ({ code: 'JQ-101', title: 'T', summary: 'S', fix: 'F', url: ADDRESS + 'JQ-101', layer: 'joobq', since: '0.7.0', ...over });
const doc = (...codes) => ({ format: 1, ranges: { joobq: [['JQ-100', 'JQ-599']], api: [['JQ-800', 'JQ-899'], ['JQ-8000', 'JQ-8999']] }, codes });

test('every code of the registry gets a page at the address JoobQ prints', () => {
  assert.equal(errorCodes.length, registry.codes.length);
  assert.ok(errorCodes.length >= 10);
  for (const [i, error] of errorCodes.entries()) {
    assert.equal(registry.codes[i].url, `${ADDRESS}${error.code}`);
    assert.match(error.code, /^JQ-\d{3,4}$/);
    assert.ok(error.title && error.summary && error.fix && error.since, error.code);
    assert.ok(LAYERS.some((layer) => layer.id === error.layer), error.code);
  }
  assert.equal(new Set(errorCodes.map((e) => e.code)).size, errorCodes.length);
});

test('the page route is the code, as printed', () => {
  const page = readFileSync(new URL('../src/pages/errors/[code].astro', import.meta.url), 'utf8');
  assert.match(page, /params: \{ code: error\.code \}/);
});

test('a registry that breaks its rules fails the build', () => {
  assert.throws(() => readCodes({ format: 2, ranges: {}, codes: [] }), /format 1/);
  assert.throws(() => readCodes(doc(entry(), entry())), /twice/);
  assert.throws(() => readCodes(doc(entry({ code: 'JQ-801', url: ADDRESS + 'JQ-801' }))), /outside the joobq range/);
  assert.throws(() => readCodes(doc(entry({ url: 'https://example.com/errors/JQ-101' }))), /points to/);
  assert.throws(() => readCodes(doc(entry({ fix: ' ' }))), /no fix/);
  assert.throws(() => readCodes(doc(entry({ layer: 'other' }))), /unknown layer/);
  assert.throws(() => readCodes(doc(entry({ code: 'JQ-8001', url: ADDRESS + 'JQ-8001', layer: 'joobq' }))), /outside/);
});

test('fields the site does not know are ignored; the old API code and a retired mark are kept', () => {
  const [error] = readCodes(doc(entry({ code: 'JQ-8001', url: ADDRESS + 'JQ-8001', layer: 'api', api_code: 'pro_required', retired: true, severity: 'high' })));
  assert.deepEqual(error, { code: 'JQ-8001', title: 'T', summary: 'S', fix: 'F', layer: 'api', since: '0.7.0', apiCode: 'pro_required', retired: true });
});
