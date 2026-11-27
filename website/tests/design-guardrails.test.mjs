// The site's look is one flat system (src/styles/global.css, MAINTAINING.md section 5): solid surfaces, 1px borders,
// tight radii, one dark theme. These scans fail the build when a component brings back an effect the system leaves out,
// so the look cannot drift back one "small exception" at a time.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';

const src = new URL('../src/', import.meta.url).pathname;
const files = readdirSync(src, { recursive: true }).filter((f) => /\.(astro|css)$/.test(f));
const read = (file) => readFileSync(join(src, file), 'utf8');

/** Every line of `file` that matches, as "file:line: text". */
const hits = (file, pattern) =>
  read(file)
    .split('\n')
    .flatMap((line, i) => (pattern.test(line) ? [`${file}:${i + 1}: ${line.trim()}`] : []));

const scan = (pattern, { except = [] } = {}) => files.filter((f) => !except.includes(f)).flatMap((f) => hits(f, pattern));

test('no gradients: surfaces are solid', () => {
  assert.deepEqual(scan(/gradient\(|bg-gradient-/), []);
});

test('no glass and no blur', () => {
  assert.deepEqual(scan(/backdrop-filter|backdrop-blur|\bblur\(|\bblur-(sm|md|lg|xl|2xl|3xl)\b/), []);
});

test('no shadows: depth is a border and a surface step', () => {
  assert.deepEqual(scan(/box-shadow|text-shadow|drop-shadow|\bshadow-(xs|sm|md|lg|xl|2xl|\[)/), []);
});

test('no pill shapes', () => {
  // The console replica copies the product, whose switch thumbs, avatars and spinners are round.
  assert.deepEqual(scan(/rounded-full|9999px|border-radius:\s*50%/, { except: ['styles/console-replica.css'] }), []);
});

test('one theme: nothing switches or re-declares colours', () => {
  assert.deepEqual(scan(/data-theme|force-dark|prefers-color-scheme/), []);
});

test('no fake window chrome (traffic lights)', () => {
  assert.deepEqual(scan(/#ff5f57|#febc2e|#28c840/i), []);
});

test('the colour tokens are the ones of the system', () => {
  const css = read('styles/global.css');
  for (const [token, value] of Object.entries({ bg: '#0b0c0e', surface: '#121417', line: '#22252a', ink: '#f4f4f5', muted: '#8e95a2', accent: '#ea580c' })) {
    assert.match(css, new RegExp(`--${token}: ${value};`, 'i'), token);
  }
});
