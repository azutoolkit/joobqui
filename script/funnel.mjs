#!/usr/bin/env node
// The weekly funnel report (docs/strategy/marketing-factory-plan.md, section 5): turns the counts of script/funnel.sql
// and what the package registries and GitHub say into the comment the Funnel workflow posts on the weekly review issue.
//   node script/funnel.mjs week [YYYY-MM-DD]                the Monday (UTC) the last complete week started on
//   node script/funnel.mjs collect                          registry downloads and GitHub counts, as JSON (best effort)
//   node script/funnel.mjs report COUNTS.json [EXTRA.json]  the report, as Markdown, with the ledger line inside
// It reads counts only: nothing here sees an organization's name or an account's address.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const DAY = 86_400_000;
const date = (d) => d.toISOString().slice(0, 10);

/** The Monday (UTC) of the week before the one `now` is in: the last week that is complete. */
export function lastCompleteWeek(now = new Date()) {
  const today = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const sinceMonday = (now.getUTCDay() + 6) % 7;
  return date(new Date(today - (sinceMonday + 7) * DAY));
}

/** `text` as a week start, or an error: a real date, written YYYY-MM-DD, that is a Monday. */
export function weekStart(text) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(text)) throw new Error(`week start must be YYYY-MM-DD, not ${JSON.stringify(text)}`);
  const d = new Date(`${text}T00:00:00Z`);
  if (Number.isNaN(d.getTime()) || date(d) !== text) throw new Error(`${text} is not a date`);
  if (d.getUTCDay() !== 1) throw new Error(`${text} is not a Monday`);
  return text;
}

/** The ISO 8601 week of a Monday, as 2026-W47: the year is the one the week's Thursday is in. */
export function isoWeek(monday) {
  const thursday = new Date(new Date(`${weekStart(monday)}T00:00:00Z`).getTime() + 3 * DAY);
  const year = thursday.getUTCFullYear();
  const week = 1 + Math.floor((thursday.getTime() - Date.UTC(year, 0, 1)) / (7 * DAY));
  return `${year}-W${String(week).padStart(2, '0')}`;
}

// The packages people install (website/src/data/sdks.ts). Go has no public download count.
const REGISTRIES = {
  pypi: { url: 'https://pypistats.org/api/packages/joobq/recent', read: (j) => ({ last_week: j?.data?.last_week }) },
  npm: { url: 'https://api.npmjs.org/downloads/point/last-week/joobq', read: (j) => ({ last_week: j?.downloads }) },
  rubygems: { url: 'https://rubygems.org/api/v1/gems/joobq.json', read: (j) => ({ total: j?.downloads }) },
  crates: { url: 'https://crates.io/api/v1/crates/joobq', read: (j) => ({ total: j?.crate?.downloads, last_90_days: j?.crate?.recent_downloads }) },
  packagist: { url: 'https://packagist.org/packages/azutoolkit/joobq.json', read: (j) => ({ total: j?.package?.downloads?.total, last_month: j?.package?.downloads?.monthly }) },
};
const REPOSITORY = 'azutoolkit/joobq';

// A count, or null: a registry that answers something else never puts text into the report.
const count = (value) => (Number.isInteger(value) && value >= 0 ? value : null);
const counts = (object) => Object.fromEntries(Object.entries(object).map(([key, value]) => [key, count(value)]));

async function json(fetchImpl, url, headers = {}) {
  const response = await fetchImpl(url, { headers: { 'User-Agent': 'joobq-funnel-report', Accept: 'application/json', ...headers }, signal: AbortSignal.timeout(20_000) });
  if (!response.ok) throw new Error(`${new URL(url).host} answered ${response.status}`);
  return response.json();
}

/**
 * Registry downloads and GitHub counts. Every source is optional: one that fails is null and named in `missing`, and
 * the report says so instead of failing. Clones and views need a token that may read the repository's traffic
 * (`token`); GitHub keeps them 14 days, which is why they are collected every week.
 */
export async function collect(fetchImpl = fetch, token = '') {
  const missing = [];
  const attempt = async (name, work) => {
    try {
      return await work();
    } catch (error) {
      missing.push(`${name}: ${String(error.message).slice(0, 120)}`);
      return null;
    }
  };
  const downloads = {};
  for (const [name, registry] of Object.entries(REGISTRIES)) {
    downloads[name] = await attempt(name, async () => counts(registry.read(await json(fetchImpl, registry.url))));
  }
  const auth = token ? { Authorization: `Bearer ${token}` } : {};
  const api = `https://api.github.com/repos/${REPOSITORY}`;
  const github = {
    repository: await attempt('github', async () => {
      const r = await json(fetchImpl, api, auth);
      return counts({ stars: r?.stargazers_count, forks: r?.forks_count });
    }),
    clones_14_days: token ? await attempt('github clones', async () => { const r = await json(fetchImpl, `${api}/traffic/clones`, auth); return counts({ count: r?.count, unique: r?.uniques }); }) : null,
    views_14_days: token ? await attempt('github views', async () => { const r = await json(fetchImpl, `${api}/traffic/views`, auth); return counts({ count: r?.count, unique: r?.uniques }); }) : null,
  };
  if (!token) missing.push('github clones and views: no token that may read traffic');
  return { downloads, github, missing };
}

const STAGES = [
  ['signup', '3. Signed up'],
  ['trial', '4. Started the trial'],
  ['connected', '5. Connected a server'],
  ['active', '6. Ran workers'],
  ['paid', '7. Paid'],
];
const REGISTRY_NAMES = { pypi: 'PyPI', npm: 'npm', rubygems: 'RubyGems', crates: 'crates.io', packagist: 'Packagist' };
const LABELS = { last_week: 'last week', last_month: 'last month', last_90_days: 'last 90 days', total: 'in all' };
const shown = (value) => (value === null || value === undefined ? 'not available' : String(value));
const day = (text) => new Date(`${text}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' });

/** The ledger line of a week: what is kept, and what the report is drawn from. */
export function ledgerLine(counted, extra = {}, generatedAt = new Date()) {
  const start = weekStart(counted.week_start);
  return {
    week: isoWeek(start),
    week_start: start,
    week_end: counted.week_end,
    generated_at: generatedAt.toISOString().replace(/\.\d+Z$/, 'Z'),
    reached: counts(Object.fromEntries(STAGES.map(([key]) => [key, counted.reached?.[key]]))),
    now: counts(counted.now ?? {}),
    downloads: extra.downloads ?? null,
    github: extra.github ?? null,
  };
}

/** The comment for the weekly review issue. */
export function report(counted, extra = {}, generatedAt = new Date()) {
  const line = ledgerLine(counted, extra, generatedAt);
  const lastDay = date(new Date(new Date(`${line.week_end}T00:00:00Z`).getTime() - DAY));
  const now = line.now;
  const out = [
    `## Funnel, week ${line.week} (${day(line.week_start)} to ${day(lastDay)})`,
    '',
    'Customer organizations that reached each stage for the first time during the week.',
    '',
    '| Stage | Organizations |',
    '|---|---|',
    ...STAGES.map(([key, label]) => `| ${label} | ${shown(line.reached[key])} |`),
    '',
    'Stages 0 to 2 (reach, visits, intent) are not measured yet: the site has no counter and Search Console is not registered.',
    '',
    `**Today** (${line.generated_at.slice(0, 10)})`,
    '',
    '| | |',
    '|---|---|',
    `| Organizations | ${shown(now.organizations)} |`,
    `| Trials running | ${shown(now.trials_running)}, of which ${shown(now.trials_stalled)} with no server after two days |`,
    `| Paying | ${shown(now.paying)} |`,
    `| Still paying after 30 days, after 90 days | ${shown(now.paying_30_days)}, ${shown(now.paying_90_days)} |`,
    `| Paid once, not paying now | ${shown(now.lapsed)} |`,
    `| Licensed by hand | ${shown(now.granted_by_hand)} |`,
    `| Extra deployments sold | ${shown(now.extra_deployments)} |`,
    `| Servers that checked in during the last 7 days | ${shown(now.servers_checked_in_7_days)} |`,
  ];
  if (line.downloads) {
    out.push('', '**Downloads**', '', '| Registry | Downloads |', '|---|---|');
    for (const [name, label] of Object.entries(REGISTRY_NAMES)) {
      const values = line.downloads[name];
      out.push(`| ${label} | ${values ? Object.entries(values).map(([key, value]) => `${shown(value)} ${LABELS[key] ?? key}`).join(', ') : 'not available'} |`);
    }
  }
  if (line.github) {
    const g = line.github;
    out.push('', `**GitHub** (${REPOSITORY})`, '', '| | |', '|---|---|');
    out.push(`| Stars, forks | ${g.repository ? `${shown(g.repository.stars)}, ${shown(g.repository.forks)}` : 'not available'} |`);
    out.push(`| Clones, last 14 days | ${g.clones_14_days ? `${shown(g.clones_14_days.count)} by ${shown(g.clones_14_days.unique)} people` : 'not available'} |`);
    out.push(`| Views, last 14 days | ${g.views_14_days ? `${shown(g.views_14_days.count)} by ${shown(g.views_14_days.unique)} people` : 'not available'} |`);
  }
  if (extra.missing?.length) out.push('', `Not collected this week: ${extra.missing.join('; ')}.`);
  out.push('', '<details><summary>Ledger line</summary>', '', '```json', JSON.stringify(line), '```', '', '</details>', '');
  return out.join('\n');
}

async function main([command, ...args]) {
  if (command === 'week') {
    console.log(args[0] ? weekStart(args[0]) : lastCompleteWeek());
  } else if (command === 'collect') {
    console.log(JSON.stringify(await collect(fetch, process.env.FUNNEL_GITHUB_TOKEN ?? '')));
  } else if (command === 'report' && args[0]) {
    const counted = JSON.parse(readFileSync(args[0], 'utf8'));
    const extra = args[1] ? JSON.parse(readFileSync(args[1], 'utf8')) : {};
    process.stdout.write(report(counted, extra));
  } else {
    console.error('Usage: funnel.mjs week [YYYY-MM-DD] | collect | report COUNTS.json [EXTRA.json]');
    process.exit(2);
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(`funnel: ${error.message}`);
    process.exit(1);
  });
}
