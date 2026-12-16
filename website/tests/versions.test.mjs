// The site prints the versions of the repository's manifests, never a number typed into the site.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { atLeast, lockedVersion, repositoryVersions, retryWording, shardVersion } from '../src/lib/versions.mjs';

const root = new URL('../../', import.meta.url);
const src = new URL('../src/', import.meta.url).pathname;

test('the versions are the ones of shard.yml and shard.lock', () => {
  const yml = readFileSync(new URL('shard.yml', root), 'utf8');
  const lock = readFileSync(new URL('shard.lock', root), 'utf8');
  assert.equal(repositoryVersions.sdk, yml.match(/^version: (.+)$/m)[1]);
  assert.ok(lock.includes(`joobq:\n    git: https://github.com/azutoolkit/joobq.git\n    version: ${repositoryVersions.core}\n`));
  // A branch pin is locked as `<release>+git.commit.<sha>`.
  assert.ok(lock.includes(`joobq-pro.git\n    version: ${repositoryVersions.pro}\n`) || lock.includes(`joobq-pro.git\n    version: ${repositoryVersions.pro}+git.commit.`));
});

test('a manifest without the version fails instead of printing nothing', () => {
  assert.throws(() => shardVersion('name: joobqui\n'));
  assert.throws(() => lockedVersion('shards:\n  redis:\n    version: 2.9.1\n', 'joobq'));
  assert.equal(lockedVersion('shards:\n  joobq:\n    git: x\n    version: 0.7.0\n\n  joobq_pro:\n    git: y\n    version: 0.5.0\n', 'joobq_pro'), '0.5.0');
});

test('retries are called randomized from JoobQ 0.7.0 on', () => {
  assert.equal(retryWording('0.5.6').noun, 'exponential backoff');
  assert.equal(retryWording('0.6.9').Adjective, 'Exponential-backoff');
  assert.equal(retryWording('0.7.0').noun, 'randomized exponential backoff');
  assert.equal(retryWording('0.10.1').Adjective, 'Randomized-backoff');
  assert.ok(atLeast('0.10.0', '0.9.9') && !atLeast('0.6.12', '0.7.0'));
});

test('no JoobQ or SDK version is typed into the site', () => {
  const typed = new RegExp(Object.values(repositoryVersions).map((v) => v.replaceAll('.', '\\.')).join('|'));
  const files = readdirSync(src, { recursive: true }).filter((f) => /\.(ts|astro|mjs)$/.test(f) && !f.includes('generated'));
  for (const file of files) assert.doesNotMatch(readFileSync(join(src, file), 'utf8'), typed, file);
});

test('the retry copy comes from retryWording', () => {
  for (const file of ['data/features.ts', 'data/comparison.ts', 'data/showcase.ts', 'data/workflow-sim.ts']) {
    assert.doesNotMatch(readFileSync(join(src, file), 'utf8'), /exponential[- ]backoff/i, file);
  }
});

// The announcement banner: its version is a placeholder filled from shard.yml, whatever the number is that day.
const announcement = readFileSync(join(src, 'data/site.config.ts'), 'utf8').match(/announcement: \{[\s\S]*?\n  \},/)[0];
const announced = [...announcement.matchAll(/^\s*(?:text|linkLabel): '([^']*)'/gm)].map((m) => m[1]);

test('the announcement names no version by hand', () => {
  assert.equal(announced.length, 2);
  for (const line of announced) assert.doesNotMatch(line, /\bv?\d+\.\d+(\.\d+)?\b/, line);
});

test('a sentence of the announcement about the SDKs shows the SDK version of shard.yml', () => {
  for (const sentence of announced[0].split('. ').filter((s) => /\bSDKs?\b/.test(s))) assert.match(sentence, /\{sdk\}/, sentence);
  assert.match(announced[0], /\{sdk\}/);
});
