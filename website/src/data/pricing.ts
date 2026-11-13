import { signUpUrl } from './site.config';

// Pricing cards. Seat, deployment and SSO limits come from the license tiers in joobqui
// (src/services/licensing/contracts.cr: Pro unlimited seats / 1 deployment / no SSO, Enterprise unlimited / 10 / SSO).
// Pro is a monthly or a yearly Stripe price the portal sells (JOOBQUI_STRIPE_PRO_MONTHLY_PRICE / _PRO_YEARLY_PRICE: keep
// the amounts here equal to them); extra Pro deployments are added by hand, at most 3 (4 in all: `Tier#max_extra_deployments`,
// enforced by `platform:extra-deployments`); more is Enterprise. Enterprise is billed annually and sold by
// contact. Their buttons open the portal's sign-up with the plan and billing period chosen.
// JoobQ Pro with a tier: every eligible deployment's heartbeat returns a paid Pro key (Licensing::Ledger, `mint_paid`,
// `servers` = the tier's deployments), whatever the tier. Free is JoobQ Core only: the self-hosted server (and with it
// the SDK gateway) serves only its setup page until an organization admin connects it (Sign in with JoobQ), and
// registering a deployment needs a paid subscription (`Ledger#register` answers 402 paid_license_required). Prices: OPERATIONS.md "Stripe" (the Stripe products).
// TODO: confirm what support each tier includes; the cards below only state what the code enforces.

export interface PricingTier {
  id: string;
  name: string;
  /** Display price, e.g. "$0" or "Contact us". */
  price: string;
  period?: string;
  /** Marks a placeholder price with a visible "placeholder" badge. Set false once real. */
  placeholder: boolean;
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
  placeholderBadge: 'placeholder',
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
    placeholder: false,
    blurb: 'JoobQ, the open-source core, in Crystal. MIT licensed, no key, no limits we enforce.',
    features: [
      'Typed jobs, queues, retries and dead letters',
      'Delayed, recurring and cron jobs',
      'Encrypted job properties',
      'A REST management API (off by default)',
      'Community support on GitHub',
    ],
    cta: { label: 'Get Started', href: '/docs/quickstart.html' },
    product: 'JoobQ Open Source · MIT',
  },
  {
    id: 'pro',
    name: 'Pro',
    price: '$79',
    period: '/ month',
    placeholder: false,
    blurb: 'One self-hosted console, unlimited accounts. Or $790 a year.',
    features: [
      'Everything in Free',
      'Self-hosted JoobQUI: unlimited console accounts, 1 deployment',
      'Up to 3 extra production deployments (4 in all): $49 / month or $490 / year each, added by our team; more is Enterprise',
      'The SDK gateway: workers in 8 more languages',
      'A JoobQ Pro key, renewed with each licence check-in',
      'Live KPIs, workflows, alerts, dead-letter triage',
      'Roles, API tokens, audit log, TOTP (no single sign-on)',
    ],
    cta: { label: 'Get Pro monthly', href: signUpUrl('pro', 'monthly') },
    secondaryCta: { label: 'Or pay $790 a year', href: signUpUrl('pro', 'yearly') },
    highlighted: true,
    product: 'JoobQUI Self-Hosted + JoobQ Pro',
    scope: { seats: 'Unlimited', deployments: '1', sso: false },
  },
  {
    id: 'enterprise',
    name: 'Enterprise',
    price: '$399',
    period: '/ month, billed annually ($4,788)',
    placeholder: false,
    blurb: 'Unlimited accounts for organisations with many operators.',
    features: [
      'Everything in Pro',
      'Unlimited accounts, 10 deployments',
      'OpenID Connect single sign-on (PKCE) and SSO group-to-role mapping',
      'More deployments by custom quote',
    ],
    cta: { label: 'Contact sales', href: 'contact' },
    product: 'JoobQUI Self-Hosted + JoobQ Pro',
    scope: { seats: 'Unlimited', deployments: '10', sso: true },
  },
];

/** The licence terms, as bullets under the cards (from pricingNote, docs/site/operate/licence.md and terms.astro). */
export const licenceTerms = [
  'Pro monthly or yearly, Enterprise yearly; billed in advance through Stripe, taxes added at checkout where they apply.',
  'No key to paste: each server connects itself with Sign in with JoobQ and fetches its licence.',
  'Seats, deployments and SSO are the limits the licence enforces, nothing hidden.',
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
    { title: 'Workers keep running', body: 'If a licence lapses, the console’s operations stop until you renew, but the SDK gateway keeps serving and workers already running go on running jobs and workflows. JoobQ Pro features need a valid key again when a process restarts.' },
    { title: 'Keys you hold', body: 'Fields sealed with AES-256-GCM under `JOOBQUI_PAYLOAD_KEYS`; the console shows them as `[encrypted]`.' },
    { title: 'Least privilege', body: 'viewer, operator and admin on every route, OIDC single sign-on, TOTP two-factor, an audit row for every change.' },
  ],
};
