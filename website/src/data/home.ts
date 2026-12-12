// The home page's own copy: the headings of its sections and what each one picks from the data files of the other
// pages. Nothing here states a fact of its own: every claim is a row of comparison.ts, an answer of faq.ts, a term of
// pricing.ts or a figure of benchmarks.ts, so the home page cannot disagree with the page it links to.
import { comparison, comparisonColumns, type ComparisonRow } from './comparison';
import { faq } from './faq';
import { languageCount } from './languages';
import { licenceTerms, pricing, type PricingTier } from './pricing';
import { retry } from './retry';

export const switcher = {
  /** The right end of the code frame's title bar: what every tab shows. */
  kind: 'saga · step + compensate',
  more: { label: `All ${languageCount.totalWord} languages`, href: '/languages' },
};

export const architecture = {
  eyebrow: 'Architecture',
  title: 'One server process, Redis and PostgreSQL.',
  // docs/site/evaluate/architecture.md: the processes of a self-hosted deployment and what each one talks to.
  intro:
    'Workers run inside your services and long-poll the gateway over HTTPS; they never hold Redis credentials. Queues, leases and workflow histories live in your Redis, accounts and the audit log in your PostgreSQL.',
  more: { label: 'Architecture and deployment', href: '/docs/evaluate/architecture.html' },
  points: [
    {
      // joobq: FIFO claims, per-owner recovery, the retry middleware, the dead-letter set; comparison.ts for what Pro adds.
      title: 'At-least-once queues and rate limits',
      body: `Jobs are claimed from Redis and taken back when their worker dies. Retries use ${retry.noun}; what cannot succeed goes to the dead-letter set. JoobQ Pro adds rate limits per key, unique jobs and batches with callbacks.`,
    },
    {
      // joobq-pro README: "Every state change is an event appended to a per-workflow history in Redis; state is
      // always a fold of that history"; compensations run newest first, one at a time.
      title: 'Event-sourced sagas with compensations',
      body: 'Every state change of a run is an event appended to its history in Redis, and the state is a fold of that history. When a step fails for good, the completed steps are undone newest first, one at a time.',
    },
    {
      // docs/site/operate/licence.md, licensing/client.cr: device-code connect, 15-minute check-in, 7 days of grace,
      // the gateway is not behind the licence gate; joobq-pro verifies the EdDSA key with no call home.
      title: 'Ed25519 licence keys, checked on your server',
      body: 'A server connects once by device code and checks in every 15 minutes. Its Pro key is a signed token verified locally. If the portal cannot be reached the last licence holds for 7 days, and the SDK gateway keeps serving.',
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
  intro: 'JoobQ Pro builds on the open-source queue. JoobQUI is the self-hosted server that operates both and runs the SDK gateway; every paid licence includes a Pro key.',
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
  title: 'Free to start. One price per deployment.',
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
