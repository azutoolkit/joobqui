import { site } from './site.config';
import { languages, languageCount, type Language } from './languages';

// The pricing page: what is free, and one card for paid support. Nothing is sold here, so no amount is typed in this
// file (tests/pricing-facts.test.mjs) and there is no plan or key to describe (tests/pricing-copy.test.mjs).
// JoobQ and JoobQ Pro (workflows and sagas, batches, unique jobs, rate limits, metrics and alert rules) are one MIT
// shard, loaded with `require "joobq"` and `require "joobq/pro"` (joobq's docs/explanation/pro-features.md). The worker
// SDKs are MIT (sdks/<language>/LICENSE). The self-hosted JoobQUI server is MIT too (the LICENSE of this repository):
// it needs no licence key, makes no call to JoobQ, and counts no accounts, deployments, server instances or workers.
// Single sign-on (docs/site/operate/access.md) and audit log streaming (docs/site/operate/audit-streaming.md) are part
// of every server.
// The first card lists every language, in two groups: Crystal runs with no server; the SDK workers run against a
// JoobQUI server, which is the second card.
// Paid support is by contact only (the owner's decision): the support card names no amount and promises no response
// time, because nothing in the repository backs one. Its link is the site's contact address (`contactUrl`).

export interface PricingCard {
  id: string;
  name: string;
  /** Which products the card is: shown as its kicker. */
  product: string;
  /** The display price: these cards cost nothing. */
  price: string;
  blurb: string;
  /** Three facts drawn as a small table under the blurb. */
  facts: { label: string; value: string }[];
  features: string[];
  cta: { label: string; href: string };
  /** Quieter links under the button. */
  secondaryCtas?: { label: string; href: string }[];
  /** The card whose button is the page's primary action. No badge and no raised card: the cards are drawn as equals. */
  highlighted?: boolean;
  /** The languages the card covers, drawn as two rows of chips: the native one(s), then the SDKs. */
  languages?: { native: { caption: string; items: Language[] }; sdk: { caption: string; items: Language[] } };
}

export const pricingHeading = {
  eyebrow: 'Pricing',
  title: 'Free to run. No plans and no licence key',
  intro:
    'JoobQ, JoobQ Pro, the worker SDKs and the self-hosted JoobQUI server are MIT licensed and cost nothing. Accounts, deployments, workers and jobs are not counted. You run the server, Redis and PostgreSQL on your own infrastructure.',
};

export const pricing: PricingCard[] = [
  {
    id: 'queue',
    name: 'JoobQ and JoobQ Pro',
    product: 'The queue and its workflows · MIT',
    price: 'Free',
    blurb: `Open-source JoobQ for Crystal, with JoobQ Pro in the same shard, and MIT worker SDKs for ${languageCount.sdks} more languages.`,
    facts: [
      { label: 'Licence', value: 'MIT' },
      { label: 'Key', value: 'None' },
      { label: 'Limits', value: 'None' },
    ],
    languages: {
      native: { caption: 'Native: runs on your Redis, no server', items: languages.filter((l) => l.native) },
      sdk: { caption: 'MIT SDKs: workers connect to a JoobQUI server', items: languages.filter((l) => !l.native) },
    },
    features: [
      'Typed jobs, queues, retries and dead letters',
      'Delayed, recurring and cron jobs',
      'Encrypted job properties',
      'Durable workflows and sagas, batches, unique jobs and rate limits in Crystal (JoobQ Pro, part of the joobq shard)',
      'A REST management API (off by default)',
      `Open-source SDKs in ${languageCount.sdks} languages, free to install`,
      'Community support on GitHub',
    ],
    // The SDK install guide (docs/site/develop/index.md): every language's install line, Crystal's shards included.
    cta: { label: 'Install an SDK', href: '/docs/develop/' },
    secondaryCtas: [{ label: 'JoobQ on GitHub', href: 'https://github.com/azutoolkit/joobq' }],
  },
  {
    id: 'joobqui',
    name: 'JoobQUI',
    product: 'The self-hosted server and console · MIT',
    price: 'Free',
    blurb: `The console, and the SDK gateway that workers in the ${languageCount.sdks} SDK languages connect to. One container on your Redis and PostgreSQL.`,
    facts: [
      { label: 'Licence', value: 'MIT' },
      { label: 'Accounts', value: 'Unlimited' },
      { label: 'Deployments', value: 'Unlimited' },
    ],
    features: [
      'Workflows, batches and rate limits through the SDKs',
      'Live KPIs, workflows, alerts, dead-letter triage',
      'Roles, API tokens, audit log, TOTP two-factor',
      'OpenID Connect single sign-on (PKCE) and SSO group-to-role mapping',
      'Audit log streaming to your SIEM',
      'As many server instances and workers as you run',
      'No licence key, and no call to JoobQ from the server',
    ],
    // docs/site/quickstart.md: the container, its setup page, a first worker.
    cta: { label: 'Start the quickstart', href: '/docs/quickstart.html' },
    secondaryCtas: [{ label: 'Tour the console', href: '/console' }],
    highlighted: true,
  },
];

/** The address behind `href: 'contact'`, as text, from the site's one contact setting. */
const contactAddress = site.contactUrl.replace(/^mailto:/, '');

/**
 * The one card that is not free: paid support or help with a deployment, arranged by email. It names no amount, and
 * its only link is the contact address (`href: 'contact'` is `site.contactUrl`, resolved by the component).
 */
export const support = {
  eyebrow: 'Paid support',
  name: 'Support and enterprise help',
  body: `Everything above is free to run. If your team wants paid support, or help with a deployment in a larger organization, write to ${contactAddress} and say what you run and what you need. It is arranged case by case, by email.`,
  /** The same in one line, for the home page. */
  short: `Paid support, or help with a deployment in a larger organization, is arranged by email: ${contactAddress}.`,
  cta: { label: 'Contact us', href: 'contact' },
};

/** The strip under the cards. Every line is backed by docs/site (evaluate/architecture.md, develop/encryption.md,
 * operate/access.md). */
export const sovereignty = {
  eyebrow: 'Security and sovereignty',
  title: 'Runs in your network, answers to your auditors',
  // The buyer's brief in the docs (docs/site/evaluate/security-and-reliability.md); the owner approved the link (2026-11-18, #119).
  brief: { label: 'Read the security and reliability brief', href: '/docs/evaluate/security-and-reliability.html' },
  // The page an engineer forwards to whoever signs off (src/pages/enterprise-ready.astro).
  onePager: { label: 'The one-page brief for your CTO', href: '/enterprise-ready' },
  items: [
    { title: 'Your network, your data', body: 'Jobs, workflow histories and payloads stay in your Redis; accounts and the audit trail in your PostgreSQL. The server makes no call to JoobQ.' },
    { title: 'Nothing to renew', body: 'The server needs no licence key and nothing in it expires. Accounts, deployments, server instances and workers are not counted.' },
    { title: 'Keys you hold', body: 'Fields sealed with AES-256-GCM under `JOOBQUI_PAYLOAD_KEYS`; the console shows them as `[encrypted]`.' },
    { title: 'Least privilege', body: 'viewer, operator and admin on every route, OIDC single sign-on, TOTP two-factor, an audit row for every change.' },
  ],
};
