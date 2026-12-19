import { pricingFacts } from '../lib/pricing-facts.mjs';
import catalog from './catalog.generated.mjs';
import { signUpUrl, trialUrl } from './site.config';
import { languages, languageCount, type Language } from './languages';

// Amounts and limits come from catalog/pricing.json (edit it, then `node script/catalog.mjs generate`), never typed here.
const facts = pricingFacts(catalog);

// Pricing cards. Seat, deployment and SSO limits come from the license tiers in joobqui
// (src/services/licensing/contracts.cr: Pro unlimited seats / 1 deployment / no SSO, Enterprise unlimited / 100 / SSO;
// `default_max_instances`: Pro 2 instances per deployment at once, Enterprise unlimited).
// Pro is a monthly or a yearly Stripe price the portal sells (the catalog holds the amounts and the lookup keys);
// extra Pro deployments are added by hand. Enterprise is billed annually and sold by contact (`self_serve: false` in the
// catalog; its button writes to sales). Pro's button starts the 14-day trial (the portal's sign-up, then Start 14-day
// trial on Deployments & licensing: no card), so a visitor runs a job before paying; the two links under it open the
// sign-up with the plan and billing period chosen, for a visitor who has decided.
// JoobQ Pro (workflows and sagas, batches, unique jobs, rate limits, metrics and alert rules) is part of the open-source
// joobq shard, MIT, loaded with `require "joobq/pro"`: no key and no plan (joobq's docs/explanation/pro-features.md). So
// Free is the whole Crystal library, Pro included, and a paid plan is the JoobQUI server alone, which needs no Pro key:
// SDK workflows, batches and rate limits work on any connected server. (The portal still returns a Pro key with each
// check-in, `Licensing::Ledger` `mint_paid`; only servers and workers built on the earlier joobq_pro shard read it.)
// The self-hosted server (and with it the SDK gateway) serves only its setup page until an organization admin connects
// it (Sign in with JoobQ), and registering a deployment needs a paid subscription (`Ledger#register` answers 402
// paid_license_required). Prices: OPERATIONS.md "Stripe" (the Stripe products).
// So the Free card lists every language, in two groups: Crystal runs with no server; the SDKs are MIT and free to
// install, and their workers run against a JoobQUI server (a paid plan).
// Support per tier is the owner's decision of 2026-11-18 (#61): Pro email support; Enterprise priority live support,
// multi-year licences, payment by invoice or purchase order, and its procurement process. "Unlimited workers": the
// licence counts deployments and server instances (contracts.cr), never worker processes.

export interface PricingTier {
  id: string;
  name: string;
  /** Display price, e.g. "$0" or "Contact us". */
  price: string;
  period?: string;
  blurb: string;
  features: string[];
  cta: { label: string; href: string };
  /** Quieter links under the button, in order, e.g. the two ways to buy. */
  secondaryCtas?: { label: string; href: string }[];
  /** The tier whose button is the page's primary action. No badge and no raised card: the plans are drawn as equals. */
  highlighted?: boolean;
  /** Which products the tier is: shown as the card's kicker. */
  product: string;
  /** The languages the tier covers, drawn as two rows of chips: the native one(s), then the SDKs. */
  languages?: { native: { caption: string; items: Language[] }; sdk: { caption: string; items: Language[] } };
  /** The deployment scope the licence enforces (contracts.cr), shown as a small table. */
  scope?: { seats: string; deployments: string; sso: boolean };
}

export const pricingHeading = {
  eyebrow: 'Pricing',
  title: 'Free to start. One price per deployment',
  intro:
    'No seat fees, no per-job fees, no metered workers. JoobQ and JoobQ Pro are open source and free; a paid plan licenses the self-hosted JoobQUI server for each deployment.',
};

export const pricing: PricingTier[] = [
  {
    id: 'free',
    name: 'Free Forever',
    price: '$0',
    blurb: `The queue, free for good: open-source JoobQ for Crystal, and MIT worker SDKs for ${languageCount.sdks} more languages. No key, no limits we enforce.`,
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
    product: 'JoobQ Open Source · MIT',
  },
  {
    id: 'pro',
    name: 'Pro',
    price: facts.pro.monthly,
    period: '/ month',
    blurb: `The console, and workflows in every SDK language, for one flat fee per deployment, unlimited accounts. ${facts.pro.yearly} a year, or month to month.`,
    features: [
      'Everything in Free',
      `Self-hosted JoobQUI: unlimited console accounts, ${facts.pro.deploymentsLabel}`,
      `Additional deployments, as many as you need (staging counts too): ${facts.pro.extraMonthly} / month or ${facts.pro.extraYearly} / year each, added by our team`,
      `The SDK gateway your workers in the ${languageCount.sdks} SDK languages connect to`,
      'Workflows, batches and rate limits through the SDKs',
      'Live KPIs, workflows, alerts, dead-letter triage',
      'Roles, API tokens, audit log, TOTP (no single sign-on)',
      'Unlimited workers',
      'Email support',
    ],
    // The trial is the button: licenceTerms below says what it is (14 days, one server, no card). Of the two
    // ways to buy, yearly comes first: twelve months for the price of ten (the catalog check keeps yearly below 12 x monthly).
    cta: { label: 'Start 14-day trial, no card', href: trialUrl },
    secondaryCtas: [
      { label: `Buy Pro yearly, ${facts.pro.yearly}`, href: signUpUrl('pro', 'yearly') },
      { label: `Or ${facts.pro.monthly} month to month`, href: signUpUrl('pro', 'monthly') },
    ],
    highlighted: true,
    product: 'JoobQUI Self-Hosted',
    scope: { seats: facts.pro.seats, deployments: facts.pro.deployments, sso: facts.pro.sso },
  },
  {
    id: 'enterprise',
    name: 'Enterprise',
    price: 'Contact us for a quote',
    period: '',
    blurb: `For security reviews and many environments: ${facts.enterprise.deploymentsLabel} and single sign-on.`,
    features: [
      'Everything in Pro',
      `${facts.enterprise.deploymentsLabel}, against ${facts.pro.deploymentsLabel} in Pro`,
      'OpenID Connect single sign-on (PKCE) and SSO group-to-role mapping',
      // docs/site/operate/audit-streaming.md: Enterprise only.
      'Audit log streaming to your SIEM',
      'More deployments by custom quote',
      'Priority live support',
      'Multi-year licences',
      'Payment by invoice or purchase order',
      'We work through your procurement process',
    ],
    cta: { label: 'Contact sales', href: 'contact' },
    product: 'JoobQUI Self-Hosted',
    scope: { seats: facts.enterprise.seats, deployments: facts.enterprise.deployments, sso: facts.enterprise.sso },
  },
];

/** The licence terms, as bullets under the cards (from docs/site/operate/licence.md and the Terms). */
export const licenceTerms = [
  'Pro monthly or yearly through Stripe, Enterprise yearly by contract; billed in advance, taxes added where they apply.',
  'No key to paste: each server connects itself with Sign in with JoobQ and fetches its licence.',
  'Seats, deployments, server instances (2 per deployment on Pro) and SSO are the licence’s limits, nothing hidden.',
  'Cancel any time: the licence runs to the end of the paid period.',
  'An unreachable portal does not end a paid period for up to 7 days after the last check-in.',
  'A 14-day trial of JoobQUI, once per organization: one server, connected like a paid one, no card.',
];

/** The enterprise strip under the pricing cards. Every line is backed by docs/site (evaluate/architecture.md,
 * operate/licence.md, develop/encryption.md, operate/access.md). */
export const sovereignty = {
  eyebrow: 'Enterprise security & sovereignty',
  title: 'Runs in your network, answers to your auditors',
  // The buyer's brief in the docs (docs/site/evaluate/security-and-reliability.md); the owner approved the link (2026-11-18, #119).
  brief: { label: 'Read the security and reliability brief', href: '/docs/evaluate/security-and-reliability.html' },
  // The page an engineer forwards to whoever signs off (src/pages/enterprise-ready.astro).
  onePager: { label: 'The one-page brief for your CTO', href: '/enterprise-ready' },
  items: [
    { title: 'Your network, your data', body: 'Jobs, workflow histories and payloads stay in your Redis; accounts and the audit trail in your PostgreSQL. Only the licence check-in leaves.' },
    { title: 'Workers keep running', body: 'If a licence lapses or a trial ends, the console’s operations stop until you renew, but the SDK gateway keeps serving: workers keep running jobs, workflows, batches and rate limits.' },
    { title: 'Keys you hold', body: 'Fields sealed with AES-256-GCM under `JOOBQUI_PAYLOAD_KEYS`; the console shows them as `[encrypted]`.' },
    { title: 'Least privilege', body: 'viewer, operator and admin on every route, OIDC single sign-on, TOTP two-factor, an audit row for every change.' },
  ],
};
