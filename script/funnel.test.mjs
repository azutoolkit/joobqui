// node --test script/funnel.test.mjs: the week arithmetic, the collectors and the report of script/funnel.mjs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { collect, isoWeek, lastCompleteWeek, ledgerLine, report, weekStart } from './funnel.mjs';

// What script/funnel.sql returns (spec/control_plane/funnel_sql_spec.cr checks these numbers against the schema).
const counted = {
  week_start: '2026-11-16',
  week_end: '2026-11-23',
  reached: { signup: 3, trial: 2, connected: 1, active: 1, paid: 1 },
  now: { organizations: 6, trials_running: 1, trials_stalled: 1, paying: 2, paying_30_days: 1, paying_90_days: 1, lapsed: 1, granted_by_hand: 1, extra_deployments: 2, servers_checked_in_7_days: 2 },
};
const at = new Date('2026-11-23T06:23:45.123Z');

test('the last complete week starts on the Monday before this week\'s', () => {
  assert.equal(lastCompleteWeek(new Date('2026-11-23T06:23:00Z')), '2026-11-16'); // run on a Monday
  assert.equal(lastCompleteWeek(new Date('2026-11-28T13:00:00Z')), '2026-11-16'); // a Saturday of the same week
  assert.equal(lastCompleteWeek(new Date('2026-11-29T23:59:59Z')), '2026-11-16'); // the Sunday that ends it
  assert.equal(lastCompleteWeek(new Date('2026-11-30T00:00:00Z')), '2026-11-23'); // the next Monday
  assert.equal(lastCompleteWeek(new Date('2027-01-04T06:00:00Z')), '2026-12-28'); // across the year
});

test('a week start is a real Monday, written YYYY-MM-DD', () => {
  assert.equal(weekStart('2026-11-16'), '2026-11-16');
  assert.throws(() => weekStart('2026-11-17'), /not a Monday/);
  assert.throws(() => weekStart('2026-02-30'), /not a date/);
  assert.throws(() => weekStart('16/11/2026'), /YYYY-MM-DD/);
  assert.throws(() => weekStart("2026-11-16'; DROP TABLE organizations; --"), /YYYY-MM-DD/);
  assert.throws(() => weekStart(''), /YYYY-MM-DD/);
});

test('weeks are named by ISO 8601', () => {
  assert.equal(isoWeek('2026-11-16'), '2026-W47');
  assert.equal(isoWeek('2025-12-29'), '2026-W01'); // the week of 1 January 2026, a Thursday
  assert.equal(isoWeek('2026-12-28'), '2026-W53'); // 2026 has 53 weeks
  assert.equal(isoWeek('2027-01-04'), '2027-W01');
});

test('the report shows every count and carries the ledger line', () => {
  const text = report(counted, {}, at);
  assert.match(text, /^## Funnel, week 2026-W47 \(16 Nov to 22 Nov\)/);
  for (const row of ['| 3. Signed up | 3 |', '| 4. Started the trial | 2 |', '| 5. Connected a server | 1 |', '| 6. Ran workers | 1 |', '| 7. Paid | 1 |']) assert.ok(text.includes(row), row);
  assert.ok(text.includes('| Trials running | 1, of which 1 with no server after two days |'));
  assert.ok(text.includes('| Still paying after 30 days, after 90 days | 1, 1 |'));
  assert.ok(text.includes('Stages 0 to 2 (reach, visits, intent) are not measured yet'));
  const line = JSON.parse(text.split('```json\n')[1].split('\n```')[0]);
  assert.deepEqual(line, { week: '2026-W47', week_start: '2026-11-16', week_end: '2026-11-23', generated_at: '2026-11-23T06:23:45Z', reached: counted.reached, now: counted.now, downloads: null, github: null });
  assert.deepEqual(line, ledgerLine(counted, {}, at));
});

test('a count that is missing or not a number is shown as not available, never as text', () => {
  const text = report({ ...counted, reached: { signup: 3, trial: '<b>2</b>' }, now: { paying: -1 } }, {}, at);
  assert.ok(text.includes('| 4. Started the trial | not available |'));
  assert.ok(text.includes('| 7. Paid | not available |'));
  assert.ok(text.includes('| Paying | not available |'));
  assert.ok(!text.includes('<b>'));
});

// A registry and GitHub that answer as the real ones do, and one registry that is down.
const answers = {
  'https://pypistats.org/api/packages/joobq/recent': { data: { last_day: 3, last_month: 120, last_week: 31 }, package: 'joobq', type: 'recent_downloads' },
  'https://api.npmjs.org/downloads/point/last-week/joobq': { downloads: 44, start: '2026-11-16', end: '2026-11-22', package: 'joobq' },
  'https://rubygems.org/api/v1/gems/joobq.json': { name: 'joobq', downloads: 510 },
  'https://packagist.org/packages/azutoolkit/joobq.json': { package: { downloads: { total: 77, monthly: 12, daily: 1 } } },
  'https://api.github.com/repos/azutoolkit/joobq': { stargazers_count: 36, forks_count: 2 },
  'https://api.github.com/repos/azutoolkit/joobq/traffic/clones': { count: 90, uniques: 21, clones: [] },
  'https://api.github.com/repos/azutoolkit/joobq/traffic/views': { count: 400, uniques: 150, views: [] },
};
const seen = [];
const fakeFetch = async (url, options) => {
  seen.push({ url, authorization: options.headers.Authorization });
  return url in answers ? { ok: true, status: 200, json: async () => answers[url] } : { ok: false, status: 503, json: async () => ({}) };
};

test('the collectors read the counts, and a source that fails is named, not fatal', async () => {
  seen.length = 0;
  const extra = await collect(fakeFetch, 'token-with-traffic');
  assert.deepEqual(extra.downloads, { pypi: { last_week: 31 }, npm: { last_week: 44 }, rubygems: { total: 510 }, crates: null, packagist: { total: 77, last_month: 12 } });
  assert.deepEqual(extra.github, { repository: { stars: 36, forks: 2 }, clones_14_days: { count: 90, unique: 21 }, views_14_days: { count: 400, unique: 150 } });
  assert.deepEqual(extra.missing, ['crates: crates.io answered 503']);
  // The token goes to GitHub and to nobody else.
  for (const call of seen) assert.equal(call.authorization, call.url.startsWith('https://api.github.com/') ? 'Bearer token-with-traffic' : undefined, call.url);

  const text = report(counted, extra, at);
  assert.ok(text.includes('| PyPI | 31 last week |'));
  assert.ok(text.includes('| crates.io | not available |'));
  assert.ok(text.includes('| Packagist | 77 in all, 12 last month |'));
  assert.ok(text.includes('| Stars, forks | 36, 2 |'));
  assert.ok(text.includes('| Clones, last 14 days | 90 by 21 people |'));
  assert.ok(text.includes('Not collected this week: crates: crates.io answered 503.'));
});

test('without a token, clones and views are left out and said to be', async () => {
  seen.length = 0;
  const extra = await collect(fakeFetch, '');
  assert.equal(extra.github.clones_14_days, null);
  assert.equal(extra.github.views_14_days, null);
  assert.deepEqual(extra.github.repository, { stars: 36, forks: 2 });
  assert.ok(extra.missing.includes('github clones and views: no token that may read traffic'));
  assert.ok(seen.every((call) => call.authorization === undefined));
  assert.ok(!seen.some((call) => call.url.includes('/traffic/')));
});
