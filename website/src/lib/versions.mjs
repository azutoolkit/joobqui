// The versions the site prints, read at build time from the repository's own manifests, so a release changes them
// with no edit here:
// - shard.yml `version:`: the JoobQUI server, and every SDK in sdks/ (one number for all, kept in step by the release);
// - shard.lock: the joobq release JoobQUI is built on. JoobQ Pro is part of that shard (`require "joobq/pro"`), so it
//   has no version of its own.
// A value that cannot be read fails the build. (A .mjs file, like samples.mjs: the site has no Node type definitions.)
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

function repositoryRoot() {
  let dir = resolve(process.cwd());
  for (let i = 0; i < 6; i++) {
    if (existsSync(join(dir, 'shard.yml')) && existsSync(join(dir, 'shard.lock'))) return dir;
    dir = dirname(dir);
  }
  throw new Error('versions: shard.yml and shard.lock not found at or above ' + process.cwd());
}

const VERSION = /^\d+\.\d+\.\d+$/;

/**
 * The top-level `version:` of a shard.yml.
 * @param {string} shardYml
 */
export function shardVersion(shardYml) {
  const found = shardYml.match(/^version:\s*(\S+)\s*$/m)?.[1];
  if (!found || !VERSION.test(found)) throw new Error('versions: no version in shard.yml');
  return found;
}

/**
 * The version a shard.lock pins for one shard. A shard locked to a branch or a commit carries the commit after the
 * release number (`<release>+git.commit.<sha>`): the site prints the release number alone.
 * @param {string} shardLock @param {string} name
 */
export function lockedVersion(shardLock, name) {
  const block = shardLock.match(new RegExp(`^  ${name}:\\n((?:    .*\\n)+)`, 'm'))?.[1];
  const found = block?.match(/^    version:\s*(\S+)\s*$/m)?.[1]?.replace(/\+git\.commit\.[0-9a-f]+$/, '');
  if (!found || !VERSION.test(found)) throw new Error(`versions: no release of ${name} in shard.lock`);
  return found;
}

/**
 * Whether version `a` is `b` or later (three plain numbers each).
 * @param {string} a @param {string} b
 */
export function atLeast(a, b) {
  const [x, y] = [a, b].map((v) => v.split('.').map(Number));
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i];
  return true;
}

/**
 * How a failed job waits before its next attempt, by JoobQ release. Up to 0.6 the wait is the exponential delay
 * itself; from 0.7.0 it is a random time between one second and that delay (`retry_jitter`, on by default:
 * joobq's src/joobq/middlewares/retry.cr and CHANGELOG).
 * @param {string} core the joobq release
 * @returns {{ noun: string, Adjective: string }}
 */
export function retryWording(core) {
  return atLeast(core, '0.7.0')
    ? { noun: 'randomized exponential backoff', Adjective: 'Randomized-backoff' }
    : { noun: 'exponential backoff', Adjective: 'Exponential-backoff' };
}

const ROOT = repositoryRoot();
const lock = readFileSync(join(ROOT, 'shard.lock'), 'utf8');

/** @type {{ core: string, sdk: string }} */
export const repositoryVersions = {
  core: lockedVersion(lock, 'joobq'),
  sdk: shardVersion(readFileSync(join(ROOT, 'shard.yml'), 'utf8')),
};
