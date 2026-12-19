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
  // A lock on a branch or a commit adds `+git.commit.<sha>` to the release number; the site prints the number alone.
  const pinned = lock.match(/^  joobq:\n    git: https:\/\/github\.com\/azutoolkit\/joobq\.git\n    version: (\d+\.\d+\.\d+)(?:\+git\.commit\.[0-9a-f]+)?\n/m);
  assert.equal(repositoryVersions.core, pinned?.[1]);
  // JoobQ Pro is part of the joobq shard from 0.9.0: no shard of its own in the lock, no version of its own on the site.
  assert.deepEqual(Object.keys(repositoryVersions), ['core', 'sdk']);
  assert.doesNotMatch(lock, /^  joobq_pro:/m);
});

test('a manifest without the version fails instead of printing nothing', () => {
  assert.throws(() => shardVersion('name: joobqui\n'));
  assert.throws(() => lockedVersion('shards:\n  redis:\n    version: 2.9.1\n', 'joobq'));
  assert.equal(lockedVersion('shards:\n  jwt:\n    git: y\n    version: 1.7.2\n\n  joobq:\n    git: x\n    version: 0.7.0\n', 'joobq'), '0.7.0');
});

test('a shard locked to a commit shows its release number, and nothing else is cut', () => {
  const lock = (version) => `shards:\n  joobq:\n    git: x\n    version: ${version}\n`;
  assert.equal(lockedVersion(lock('0.9.0+git.commit.3c6dc7e571f698161b16bafc043b58d88cd5107e'), 'joobq'), '0.9.0');
  assert.equal(lockedVersion(lock('0.9.0'), 'joobq'), '0.9.0');
  for (const version of ['0.9.0-rc.1', '0.9.0+build.5', '0.9', '+git.commit.3c6dc7e']) assert.throws(() => lockedVersion(lock(version), 'joobq'), version);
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
