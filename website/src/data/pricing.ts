import { pricingFacts } from '../lib/pricing-facts.mjs';
import catalog from './catalog.generated.mjs';
import { signUpUrl } from './site.config';

// Amounts and limits come from catalog/pricing.json (edit it, then `node script/catalog.mjs generate`), never typed here.
const facts = pricingFacts(catalog);

// Pricing cards. Seat, deployment and SSO limits come from the license tiers in joobqui
// (src/services/licensing/contracts.cr: Pro unlimited seats / 1 deployment / no SSO, Enterprise unlimited / 100 / SSO;
// `default_max_instances`: Pro 2 instances per deployment at once, Enterprise unlimited).
// Pro is a monthly or a yearly Stripe price the portal sells (the catalog holds the amounts and the lookup keys);
// extra Pro deployments are added by hand. Enterprise is billed annually and sold by contact (`self_serve: false` in the
// catalog; its button writes to sales). Pro's buttons open the portal's sign-up with the plan and billing period chosen.
// JoobQ Pro with a tier: every eligible deployment's heartbeat returns a paid Pro key (Licensing::Ledger, `mint_paid`,
// `servers` = the tier's deployments), whatever the tier. Free is JoobQ Core only: the self-hosted server (and with it
// the SDK gateway) serves only its setup page until an organization admin connects it (Sign in with JoobQ), and
// registering a deployment needs a paid subscription (`Ledger#register` answers 402 paid_license_required). Prices: OPERATIONS.md "Stripe" (the Stripe products).
// TODO(#61): confirm what support each tier includes; the cards below only state what the code enforces.

export interface PricingTier {
  id: string;
  name: string;
  /** Display price, e.g. "$0" or "Contact us". */
  price: string;
  period?: string;
  blurb: string;
  features: string[];
  cta: { label: string; href: string };
  /** A second, quieter link under the button, e.g. the yearly sign-up. */
  secondaryCta?: { label: string; href: string };
  highlighted?: boolean;
  /** Which products the tier is: shown as the card's kicker. */
  product: string;
  /** The deployment scope the licence enforces (contracts.cr), shown as a small table. */
  scope?: { seats: string; deployments: string; sso: boolean };
}

export const pricingHeading = {
  eyebrow: 'Pricing',
  title: 'Free to start, licensed when you run the console',
  intro:
    'JoobQ is open source and free. A paid plan licenses the self-hosted JoobQUI server for your deployments, and every one of them includes JoobQ Pro: there is no separate Pro price.',
  // Shown on the highlighted tier. Not "Most popular": there are no sales figures to back that.
  popularBadge: 'Recommended',
};

export const pricingNote =
  'Paid plans are licenses for the self-hosted JoobQUI server (each deployment connects itself with Sign in with JoobQ; there is no key to paste), billed through Stripe; taxes are added at checkout where they apply. Each licensed deployment also receives a JoobQ Pro key with its licence check-in. Seat, deployment and SSO limits are the ones the license enforces. Cancel at any time: the license runs to the end of the paid period.';

export const pricing: PricingTier[] = [
  {
    id: 'free',
    name: 'Free Forever',
    price: '$0',
    blurb: 'JoobQ, the open-source core, in Crystal. MIT licensed, no key, no limits we enforce.',
    features: [
      'Typed jobs, queues, retries and dead letters',
      'Delayed, recurring and cron jobs',
      'Encrypted job properties',
      'A REST management API (off by default)',
      'Community support on GitHub',
    ],
    // The library itself: the docs' Quickstart begins with buying a licence, which this tier does not need.
    cta: { label: 'Get it on GitHub', href: 'https://github.com/azutoolkit/joobq' },
    product: 'JoobQ Open Source · MIT',
  },
  {
    id: 'pro',
    name: 'Pro',
    price: facts.pro.monthly,
    period: '/ month',
    blurb: `One licence per deployment, unlimited accounts. ${facts.pro.yearly} a year, or month to month.`,
    features: [
      'Everything in Free',
      `Self-hosted JoobQUI: unlimited console accounts, ${facts.pro.deploymentsLabel}`,
      `Each further deployment (staging counts too): ${facts.pro.extraMonthly} / month or ${facts.pro.extraYearly} / year, added by our team`,
      'The SDK gateway: workers in 8 more languages',
      'A JoobQ Pro key, renewed with each licence check-in',
      'Live KPIs, workflows, alerts, dead-letter triage',
      'Roles, API tokens, audit log, TOTP (no single sign-on)',
    ],
    // Yearly is the primary choice: twelve months for the price of ten (the catalog check keeps yearly below 12 x monthly).
    cta: { label: `Get Pro yearly, ${facts.pro.yearly}`, href: signUpUrl('pro', 'yearly') },
    secondaryCta: { label: `Or ${facts.pro.monthly} month to month`, href: signUpUrl('pro', 'monthly') },
    highlighted: true,
    product: 'JoobQUI Self-Hosted + JoobQ Pro',
    scope: { seats: facts.pro.seats, deployments: facts.pro.deployments, sso: facts.pro.sso },
  },
  {
    id: 'enterprise',
    name: 'Enterprise',
    price: `From ${facts.enterprise.yearly}`,
    period: '/ year, by invoice',
    blurb: `${facts.enterprise.deploymentsLabel} and single sign-on, for organisations with many operators.`,
    features: [
      'Everything in Pro',
      `${facts.enterprise.deploymentsLabel}, against ${facts.pro.deploymentsLabel} in Pro`,
      'OpenID Connect single sign-on (PKCE) and SSO group-to-role mapping',
      'More deployments by custom quote',
    ],
    cta: { label: 'Contact sales', href: 'contact' },
    product: 'JoobQUI Self-Hosted + JoobQ Pro',
    scope: { seats: facts.enterprise.seats, deployments: facts.enterprise.deployments, sso: facts.enterprise.sso },
  },
];

/** The licence terms, as bullets under the cards (from pricingNote, docs/site/operate/licence.md and terms.astro). */
export const licenceTerms = [
  'Pro monthly or yearly through Stripe, Enterprise yearly by contract; billed in advance, taxes added where they apply.',
  'No key to paste: each server connects itself with Sign in with JoobQ and fetches its licence.',
  'Seats, deployments, server instances (2 per deployment on Pro) and SSO are the licence’s limits, nothing hidden.',
  'Cancel any time: the licence runs to the end of the paid period.',
  'An unreachable portal does not end a paid period for up to 7 days after the last check-in.',
  'A 14-day JoobQ Pro trial key, once per organization, from the portal.',
];

/** The enterprise strip under the pricing cards. Every line is backed by docs/site (evaluate/architecture.md,
 * operate/licence.md, develop/encryption.md, operate/access.md). */
export const sovereignty = {
  eyebrow: 'Enterprise security & sovereignty',
  title: 'Runs in your network, answers to your auditors',
  items: [
    { title: 'Your network, your data', body: 'Jobs, workflow histories and payloads stay in your Redis; accounts and the audit trail in your PostgreSQL. Only the licence check-in leaves.' },
    { title: 'Workers keep running', body: 'If a licence lapses, the console’s operations stop until you renew, but the SDK gateway keeps serving: workers go on running jobs and workflows.' },
    { title: 'Keys you hold', body: 'Fields sealed with AES-256-GCM under `JOOBQUI_PAYLOAD_KEYS`; the console shows them as `[encrypted]`.' },
    { title: 'Least privilege', body: 'viewer, operator and admin on every route, OIDC single sign-on, TOTP two-factor, an audit row for every change.' },
  ],
};
