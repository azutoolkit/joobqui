// The home page's own copy: the headings of its sections and what each one picks from the data files of the other
// pages. Nothing here states a fact of its own: every claim is a row of comparison.ts, an answer of faq.ts, a term of
// pricing.ts or a figure of benchmarks.ts, so the home page cannot disagree with the page it links to. The problem
// section and the closing band are words around those facts (the saga's compensations, the 14-day trial on one
// server) and name no other product.
import { comparison, comparisonColumns, type ComparisonRow } from './comparison';
import { faq } from './faq';
import { languageCount } from './languages';
import { licenceTerms, pricing, type PricingTier } from './pricing';
import { retry } from './retry';
import { trialUrl } from './site.config';

export const switcher = {
  /** The right end of the code frame's title bar: what every tab shows. */
  kind: 'saga · step + compensate',
  more: { label: `All ${languageCount.totalWord} languages`, href: '/languages' },
};

/** Section 01: why a job queue stops being enough. Words only; the sections after it show each part. */
export const problem = {
  eyebrow: 'Why JoobQ',
  title: 'Background work outgrows the job queue.',
  body: [
    'It starts with an email send and a nightly report. Then it is a checkout that charges a card, books inventory and ships a label, and a failure at step three leaves the first two half done.',
    'A job queue retries the failed step, but it cannot undo the two before it. JoobQ Pro records every run as events in your own Redis and, when a step fails for good, runs the compensations for the steps that already finished.',
  ],
  more: { label: 'How a saga undoes its steps', href: '/workflows' },
};

export const architecture = {
  eyebrow: 'Architecture',
  title: 'One server process, your Redis, your PostgreSQL.',
  // docs/site/evaluate/architecture.md: the processes of a self-hosted deployment and what each one talks to.
  intro:
    'Your workers run inside your own services and long-poll the SDK gateway over HTTPS, so they never hold Redis credentials. Queues, leases and workflow histories live in your Redis; accounts and the audit log live in your PostgreSQL.',
  more: { label: 'Architecture and deployment', href: '/docs/evaluate/architecture.html' },
  points: [
    {
      // joobq: FIFO claims, per-owner recovery, the retry middleware, the dead-letter set; comparison.ts for what Pro adds.
      title: 'At-least-once queues and rate limits',
      body: `Jobs are claimed from Redis and taken back when their worker dies. Retries use ${retry.noun}; what cannot succeed goes to the dead-letter set. JoobQ Pro adds rate limits per key, unique jobs and batches with callbacks.`,
    },
    {
      // joobq's docs/explanation/durable-workflows.md: "Every transition is a numbered history event, and the run's
      // state is folded from those events"; compensations run newest first, one at a time.
      title: 'Event-sourced sagas with compensations',
      body: 'Every state change of a run is an event appended to its history in Redis, and the state is a fold of that history. When a step fails for good, the completed steps are undone newest first, one at a time.',
    },
    {
      // docs/site/operate/licence.md, licensing/client.cr: device-code connect, 15-minute check-in, 7 days of grace,
      // the gateway is not behind the licence gate. docs/site/evaluate/security-and-reliability.md: the licence is a
      // signed token (RS256) checked against public keys compiled into the server. JoobQ Pro has no key to check.
      title: 'A signed licence, checked on your server',
      body: 'A server connects once by device code and checks in every 15 minutes. Its licence is a signed token (RS256) the server verifies itself, against public keys built into it. If the portal cannot be reached the last licence holds for 7 days, and the SDK gateway keeps serving.',
    },
  ],
};

/** The rows of the comparison the home page shows, by their `feature` text. A name that is not a row fails the build. */
const EDITION_ROWS = [
  'Delivery',
  'Typed jobs, Redis queues, per-queue workers',
  'Encrypted payloads (AES-256-GCM)',
  'Unique jobs (enqueue deduplication)',
  'Rate limiting (per key, across processes)',
  'Batches with completion callbacks',
  'Event-sourced history in Redis',
  'Sagas: compensation newest first',
  'RBAC, SSO and audit log',
];
const allRows = comparison.flatMap((group) => group.rows);
// The Delivery row's feature is "Delivery"; retries carry the release's wording, so they are matched by prefix.
const rowNamed = (feature: string): ComparisonRow => {
  const found = allRows.find((row) => row.feature === feature);
  if (!found) throw new Error(`home: comparison.ts has no row "${feature}"`);
  return found;
};

export const editions = {
  eyebrow: 'Editions',
  title: 'Free where it counts. Licensed where it saves you time.',
  intro: 'The Crystal queue and its durable workflows (JoobQ Pro) are MIT and run with no key and no limits we enforce. A licence adds JoobQUI, the self-hosted server that runs the console and the SDK gateway your other languages connect through. Everything runs on your servers either way.',
  columns: comparisonColumns,
  rows: EDITION_ROWS.map(rowNamed),
  more: { label: 'Full feature matrix', href: '/comparison' },
};

const tier = (id: string): PricingTier => {
  const found = pricing.find((t) => t.id === id);
  if (!found) throw new Error(`home: pricing.ts has no tier "${id}"`);
  return found;
};
const answer = (question: string): string => {
  const found = faq.find((item) => item.question === question);
  if (!found?.short) throw new Error(`home: faq.ts has no short answer to "${question}"`);
  return found.short;
};
const term = (start: string): string => {
  const found = licenceTerms.find((line) => line.startsWith(start));
  if (!found) throw new Error(`home: pricing.ts has no licence term starting "${start}"`);
  return found;
};

export const homePricing = {
  eyebrow: 'Pricing',
  title: 'One price per deployment. Unlimited seats and workers.',
  intro: 'Start free with the open-source queue and its workflows in Crystal. Add Pro when you need the console and workers in other languages, for a flat fee that does not count jobs, users or workers.',
  tiers: [tier('free'), tier('pro')],
  /** How many of a tier's features the home card lists; the pricing page lists all. */
  featureCount: 6,
  enterprise: { tier: tier('enterprise'), link: { label: 'See all plans', href: '/pricing' } },
  questions: [
    { question: 'Does the server need to reach you?', answer: answer('What happens if the console cannot reach the license service?') },
    { question: 'What happens when I cancel?', answer: `${term('Cancel any time')} ${term('Pro monthly or yearly')}` },
    { question: 'Where does our data live?', answer: answer('Where does my data live with the self-hosted console?') },
    { question: 'What does one licence cover?', answer: answer('What does one licence cover?') },
  ],
  more: { label: 'All questions', href: '/pricing#faq' },
};

/** The band that closes the home page: the trial, and the Quickstart for anyone who wants to read first. */
export const closing = {
  title: 'Run your first saga this afternoon.',
  body: 'Fourteen days of JoobQUI on one server. No card, and your data stays where it is.',
  primary: { label: 'Start free trial', href: trialUrl },
  secondary: { label: 'Read the quickstart', href: '/docs/quickstart.html' },
};
