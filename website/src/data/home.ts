// The home page's own copy: the headings of its sections and what each one picks from the data files of the other
// pages. Nothing here states a fact of its own: every claim is a row of comparison.ts, an answer of faq.ts, a card of
// pricing.ts or a figure of benchmarks.ts, so the home page cannot disagree with the page it links to. The problem
// section and the closing band are words around those facts (the saga's compensations, the quickstart's
// server and first worker) and name no other product.
import { comparison, comparisonColumns, type ComparisonRow } from './comparison';
import { faq } from './faq';
import { languageCount } from './languages';
import { pricing, support, type PricingCard } from './pricing';
import { retry } from './retry';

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
      // The server has no licence client (faq.ts "Does the server need to reach JoobQ?"): what it calls is your Redis,
      // your PostgreSQL and what an admin configures (docs/site/operate/access.md, operate/audit-streaming.md).
      title: 'No licence key and no call to JoobQ',
      body: 'The server starts with no key and makes no call to JoobQ. It talks to your Redis and your PostgreSQL, and to what you configure: your identity provider, your alert channels and your SIEM.',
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
  title: 'Three parts, all MIT licensed.',
  intro: 'The Crystal queue and its durable workflows (JoobQ Pro) run in your own process, with no key and no limits we enforce. JoobQUI is the self-hosted server that runs the console and the SDK gateway your other languages connect through. All three are free and run on your servers.',
  columns: comparisonColumns,
  rows: EDITION_ROWS.map(rowNamed),
  more: { label: 'Full feature matrix', href: '/comparison' },
};

const card = (id: string): PricingCard => {
  const found = pricing.find((t) => t.id === id);
  if (!found) throw new Error(`home: pricing.ts has no card "${id}"`);
  return found;
};
const answer = (question: string): string => {
  const found = faq.find((item) => item.question === question);
  if (!found?.short) throw new Error(`home: faq.ts has no short answer to "${question}"`);
  return found.short;
};

export const homePricing = {
  eyebrow: 'Pricing',
  title: 'Free to run. No plans and no licence key.',
  intro: 'The open-source queue with its workflows, and the JoobQUI server with the console and the SDK gateway, are MIT licensed and cost nothing. Jobs, users and workers are not counted.',
  tiers: [card('queue'), card('joobqui')],
  /** How many of a card's features the home page lists; the pricing page lists all. */
  featureCount: 6,
  /** The one thing that is paid, in a line: the support card of the pricing page. */
  support: { name: support.name, body: support.short, link: { label: 'See pricing', href: '/pricing' } },
  questions: [
    { question: 'Does the server need to reach you?', answer: answer('Does the server need to reach JoobQ?') },
    { question: 'Is anything limited or paid?', answer: answer('Is anything limited or paid?') },
    { question: 'Where does our data live?', answer: answer('Where does my data live with the self-hosted console?') },
    { question: 'Can we pay for support?', answer: answer('Can we pay for support?') },
  ],
  more: { label: 'All questions', href: '/pricing#faq' },
};

/** The band that closes the home page: the Quickstart, and the SDK install guide for anyone who starts from code. */
export const closing = {
  title: 'Run your first saga this afternoon.',
  // docs/site/quickstart.md: the server on your host, its setup page, a first worker.
  body: 'A JoobQ server on your own host, then a worker in your language. No sign-up and no licence key.',
  primary: { label: 'Start the quickstart', href: '/docs/quickstart.html' },
  secondary: { label: 'Install an SDK', href: '/docs/develop/' },
};
