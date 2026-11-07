import { signUpUrl } from './site.config';

// Pricing cards. Seat, deployment and SSO limits come from the license tiers in joobqui
// (src/services/licensing/contracts.cr: Starter 5 seats / 1 deployment / no SSO, Team 25 / 3 / SSO,
// Enterprise unlimited / 10 / SSO). Starter and Team are the monthly Stripe prices the portal sells
// (JOOBQUI_STRIPE_STARTER_PRICE / JOOBQUI_STRIPE_TEAM_PRICE: keep the amounts here equal to them); Enterprise is
// sold by contact. Their buttons open the portal's sign-up with the plan chosen.
// JoobQ Pro with a tier: every eligible deployment's heartbeat returns a paid Pro key (Licensing::Ledger, `mint_paid`,
// `servers` = the tier's deployments), whatever the tier. Free is JoobQ Core only: the self-hosted server (and with it
// the SDK gateway) does not start without a licence key, and registering a deployment needs a paid subscription
// (`Ledger#register` answers 402 paid_license_required). Prices: OPERATIONS.md "Stripe" (the Stripe products).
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
  highlighted?: boolean;
}

export const pricingHeading = {
  eyebrow: 'Pricing',
  title: 'Free to start, licensed when you run the console',
  placeholderBadge: 'placeholder',
  // Shown on the highlighted tier. Not "Most popular": there are no sales figures to back that.
  popularBadge: 'Recommended',
};

export const pricingNote =
  'Paid tiers are monthly licenses for the self-hosted JoobQUI server (a jq_lic_… key per deployment), billed through Stripe; taxes are added at checkout where they apply. Each licensed deployment also receives a JoobQ Pro key with its licence heartbeat. Seat, deployment and SSO limits are the ones the license enforces. Cancel at any time: the license runs to the end of the paid month.';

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
    cta: { label: 'Start the quickstart', href: '/docs/tutorials/01-first-10-minutes' },
  },
  {
    id: 'starter',
    name: 'Starter',
    price: '$49',
    period: '/ month',
    placeholder: false,
    blurb: 'One self-hosted console for a small team.',
    features: [
      'Everything in Free',
      'Self-hosted JoobQUI: 5 seats, 1 deployment',
      'The SDK gateway: workers in 8 more languages',
      'A JoobQ Pro key, renewed by the licence heartbeat',
      'Live KPIs, workflows, alerts, dead-letter triage',
      'Roles, API tokens, audit log, TOTP',
    ],
    cta: { label: 'Get Starter', href: signUpUrl('starter') },
  },
  {
    id: 'team',
    name: 'Team',
    price: '$199',
    period: '/ month',
    placeholder: false,
    blurb: 'Up to 3 deployments and single sign-on.',
    features: [
      'Everything in Starter',
      '25 seats, 3 deployments',
      'OpenID Connect single sign-on (PKCE)',
      'SSO group-to-role mapping',
    ],
    cta: { label: 'Get Team', href: signUpUrl('team') },
    highlighted: true,
  },
  {
    id: 'enterprise',
    name: 'Enterprise',
    price: 'Contact us',
    placeholder: false,
    blurb: 'Unlimited seats for organisations with many operators.',
    features: [
      'Everything in Team',
      'Unlimited seats, 10 deployments',
      'Terms agreed with you', // TODO: confirm Enterprise terms and support
    ],
    cta: { label: 'Contact sales', href: 'contact' },
  },
];
