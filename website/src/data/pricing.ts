import { languages, languageCount, type Language } from './languages';

// The "pricing" page: there is no price. JoobQ, JoobQ Pro and JoobQUI are free and open source software under the MIT
// License. No licence key, no trial, no tiers, no seat, deployment or instance limits, and the server never calls home.
// The three cards are the three parts of the ecosystem, each free; nothing is sold here.

export interface PricingTier {
  id: string;
  name: string;
  /** Display price: "$0" for every part. */
  price: string;
  period?: string;
  blurb: string;
  features: string[];
  cta: { label: string; href: string };
  /** Quieter links under the button, in order. */
  secondaryCtas?: { label: string; href: string }[];
  /** The card whose button is the page's primary action. No badge and no raised card: the parts are drawn as equals. */
  highlighted?: boolean;
  /** What the part is: shown as the card's kicker. */
  product: string;
  /** The languages the part covers, drawn as two rows of chips: the native one(s), then the SDKs. */
  languages?: { native: { caption: string; items: Language[] }; sdk: { caption: string; items: Language[] } };
}

export const pricingHeading = {
  eyebrow: 'Pricing',
  title: 'Free and open source',
  intro:
    'JoobQ, JoobQ Pro and JoobQUI are released under the MIT License. There is nothing to buy: no licence key, no trial, no tiers, no seat or deployment limits. Every feature is on for everyone, on your own servers.',
};

export const pricing: PricingTier[] = [
  {
    id: 'joobq',
    name: 'JoobQ',
    price: '$0',
    blurb: `The queue: open-source JoobQ for Crystal, and MIT worker SDKs for ${languageCount.sdks} more languages.`,
    languages: {
      native: { caption: 'Native: runs on your Redis, no server', items: languages.filter((l) => l.native) },
      sdk: { caption: 'MIT SDKs: workers connect to a JoobQUI server', items: languages.filter((l) => !l.native) },
    },
    features: [
      'Typed jobs, queues, retries and dead letters',
      'Delayed, recurring and cron jobs',
      'Encrypted job properties',
      'A REST management API (off by default)',
      `Open-source SDKs in ${languageCount.sdks} languages`,
    ],
    // The SDK install guide (docs/site/develop/index.md): every language's install line, Crystal's shards included.
    cta: { label: 'Install an SDK', href: '/docs/develop/' },
    secondaryCtas: [{ label: 'JoobQ on GitHub', href: 'https://github.com/azutoolkit/joobq' }],
    product: 'Job queue · MIT',
  },
  {
    id: 'pro',
    name: 'JoobQ Pro',
    price: '$0',
    blurb: 'Durable workflows and the heavier queue features, as an MIT shard. No key: add it to shard.yml and use it.',
    features: [
      'Event-sourced workflows and sagas with compensation',
      'Signals, timers, queries, child workflows, replay',
      'Batches with completion callbacks',
      'Unique jobs, per-key rate limits, cooperative timeouts',
      'Latency percentiles and alert rules',
    ],
    cta: { label: 'Build your first workflow', href: '/docs/develop/workflows/' },
    secondaryCtas: [{ label: 'JoobQ Pro on GitHub', href: 'https://github.com/azutoolkit/joobq-pro' }],
    product: 'Workflow engine · MIT',
  },
  {
    id: 'console',
    name: 'JoobQUI',
    price: '$0',
    blurb: 'The self-hosted server: the operator console and the SDK gateway. Unlimited accounts, servers and workers.',
    features: [
      `The SDK gateway your workers in the ${languageCount.sdks} SDK languages connect to`,
      'Live KPIs, workflows, alerts, dead-letter triage',
      'Roles, API tokens, audit log, TOTP two-factor',
      'OpenID Connect single sign-on with group-to-role mapping',
      'Audit log streaming to your SIEM',
    ],
    cta: { label: 'Get started', href: '/docs/quickstart.html' },
    secondaryCtas: [{ label: 'JoobQUI on GitHub', href: 'https://github.com/azutoolkit/joobqui' }],
    highlighted: true,
    product: 'Console and gateway · MIT',
  },
];

/** What "free and open source" means here, as bullets under the cards. */
export const licenceTerms = [
  'MIT License for JoobQ, JoobQ Pro, JoobQUI and every SDK: use, change and redistribute them, commercially too.',
  'No licence key and no account: the server starts on its setup page and asks only for PostgreSQL, Redis and its public address.',
  'No call home: the server contacts nothing of ours, at start or later.',
  'No limits we enforce: accounts, servers, instances, workers, queues and jobs are yours to count.',
  'Every feature is on: workflows, batches, rate limits, single sign-on and audit streaming included.',
  'Provided as is, without warranty, as the MIT License says. Help is on GitHub issues and discussions.',
];

/** The strip under the cards. Every line is backed by docs/site (evaluate/architecture.md, develop/encryption.md,
 * operate/access.md). */
export const sovereignty = {
  eyebrow: 'Security & sovereignty',
  title: 'Runs in your network, answers to your auditors',
  // The buyer's brief in the docs (docs/site/evaluate/security-and-reliability.md).
  brief: { label: 'Read the security and reliability brief', href: '/docs/evaluate/security-and-reliability.html' },
  // The page an engineer forwards to whoever signs off (src/pages/enterprise-ready.astro).
  onePager: { label: 'The one-page brief for your CTO', href: '/enterprise-ready' },
  items: [
    { title: 'Your network, your data', body: 'Jobs, workflow histories and payloads stay in your Redis; accounts and the audit trail in your PostgreSQL. Nothing is sent to us.' },
    { title: 'No vendor switch', body: 'There is no licence to lapse and no service of ours the server depends on. It keeps running whatever happens to us, and the source is yours to read and build.' },
    { title: 'Keys you hold', body: 'Fields sealed with AES-256-GCM under `JOOBQUI_PAYLOAD_KEYS`; the console shows them as `[encrypted]`.' },
    { title: 'Least privilege', body: 'viewer, operator and admin on every route, OIDC single sign-on, TOTP two-factor, an audit row for every change.' },
  ],
};
