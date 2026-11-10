// Site-wide settings: names, links, navigation, the announcement banner and the hero copy.
// Components read everything from here; change copy in this file, not in a component.

export interface NavLink {
  label: string;
  /** In-page anchor ("#pricing") or a site path ("/docs"). Site paths get the base prefix. */
  href: string;
}

export interface Announcement {
  enabled: boolean;
  /**
   * Short text; keep it under ~90 characters so it fits on one line on a laptop. `{core}`, `{pro}` and `{crystal}`
   * are replaced by the matching entry of `versions`, drawn as a mono version tag.
   */
  text: string;
  linkLabel?: string;
  href?: string;
}

export interface Cta {
  label: string;
  href: string;
}

export interface HeroCopy {
  eyebrow: string;
  headline: string;
  subheadline: string;
  primary: Cta;
  secondary: Cta;
}

export interface Product {
  id: 'oss' | 'pro' | 'console';
  name: string;
}

/** A short fact the product backs, shown in the hero and the footer. */
export interface TrustCue {
  /** Which hand-drawn icon the hero's bento grid shows (Hero.astro). */
  icon: 'server' | 'scale' | 'key' | 'log';
  label: string;
  detail: string;
}

/** A card of the "Engineering guarantees" bar under the hero: a fact with the code or file that backs it. */
export interface Guarantee {
  label: string;
  title: string;
  detail: string;
  /** Mono tokens shown under the detail: names of the real constructs. */
  specs: string[];
  tone: 'accent' | 'pro' | 'ok' | 'warn';
}

export interface SiteConfig {
  name: string;
  title: string;
  description: string;
  /** The SaaS control plane's console sign-in page: the navbar's "Control Plane Login" button. */
  controlPlaneUrl: string;
  controlPlaneLogin: string;
  /** Where "Contact sales" and Enterprise CTAs point. */
  contactUrl: string;
  /** The legal entity behind the site, shown on the Terms and the Privacy Policy (keep equal to the Stripe account). */
  company: { legalName: string; tradingName: string; address: string[]; supportEmail: string };
  versions: { core: string; pro: string; crystal: string };
  products: Product[];
  nav: NavLink[];
  navCta: Cta;
  announcement: Announcement;
  hero: HeroCopy;
  /** Only claims the source backs: no certifications, SLAs, customer logos or tamper-proof audit. */
  trust: TrustCue[];
  guaranteesHeading: { eyebrow: string; title: string };
  guarantees: Guarantee[];
  /** The console-style mono line in the footer. */
  footerTagline: string;
  footer: { heading: string; links: NavLink[] }[];
  copyright: string;
  notFound: { title: string; body: string; home: string; docs: string };
}

// The control plane (Dockerfile, `joobqui-control-plane`) serves its console under /ui/ (NUXT_APP_BASE_URL=/ui/,
// `/` redirects there: src/handlers/control_plane/http.cr). The console has no separate login route: for a
// signed-out visitor frontend/console/app.vue renders the sign-in form at the console root.
// Its final address is app.joobq.io (render.yaml `domains`), also the Authly issuer in every licence key.
const controlPlaneUrl = 'https://app.joobq.io/ui/';
/** Opens the portal's sign-up form with a plan chosen (frontend/console/app.vue reads `signup` and `plan`). */
export const signUpUrl = (plan: 'starter' | 'team'): string => `${controlPlaneUrl}?signup=1&plan=${plan}`;

export const site: SiteConfig = {
  name: 'JoobQ',
  title: 'JoobQ: job queues and durable workflows for 9 languages, first-class in Crystal',
  description:
    'Open-source Redis job queues for Crystal, worker SDKs for 8 more languages, durable workflows and sagas with JoobQ Pro, and JoobQUI, a self-hosted operator console.',
  controlPlaneUrl,
  controlPlaneLogin: 'Licence portal',
  // TODO: confirm this mailbox exists before launch (the console's NUXT_PUBLIC_SALES_URL uses the same address).
  contactUrl: 'mailto:sales@joobq.io',
  company: {
    legalName: 'Alojia, LLC',
    tradingName: 'JoobQ',
    address: ['303 Lawrence Ave', 'Hasbrouck Heights, NJ 07604', 'United States'],
    supportEmail: 'support@joobq.io',
  },
  // The current releases, from each repository's shard.yml and joobqui's shard.lock: joobq `version: 0.5.6`
  // (`crystal: ">= 1.22.0"`) and joobq-pro `version: 0.4.1` (tag v0.4.1, `crystal: ">= 1.22.0"`, needs joobq
  // ">= 0.5.6, < 0.6.0"). crystal is that floor (joobqui itself builds with >= 1.22.2).
  versions: { core: '0.5.6', pro: '0.4.1', crystal: '1.22.0' },
  products: [
    { id: 'oss', name: 'JoobQ' },
    { id: 'pro', name: 'JoobQ Pro' },
    { id: 'console', name: 'JoobQUI' },
  ],
  nav: [
    { label: 'Features', href: '#features' },
    { label: 'Languages', href: '#sdks' },
    { label: 'Workflows', href: '#workflows' },
    { label: 'Console', href: '#console' },
    { label: 'Comparison', href: '#comparison' },
    { label: 'Pricing', href: '#pricing' },
    { label: 'Docs', href: '/docs/' },
  ],
  navCta: { label: 'Get Started', href: '/docs/quickstart.html' },
  announcement: {
    enabled: true,
    // joobq-pro v0.4.1 (shard.yml, joobqui shard.lock); its README still calls the typed Crystal DSL "an additive authoring
    // preview" (available since v0.2.2).
    text: 'JoobQ Pro {pro} runs on JoobQ {core}. Typed Crystal workflow DSL: authoring preview.',
    linkLabel: 'Build your first workflow',
    href: '/docs/develop/workflows/',
  },
  hero: {
    eyebrow: 'Open source core · Pro workflows · Self-hosted console',
    // The brief asked for "Sub-Millisecond ..."; the repository's measurements do not back a
    // sub-millisecond claim (design/implementation-validation.md), so the headline names no number.
    // 9 languages: Crystal (the joobq / joobq_pro shards) plus the 8 SDKs in joobqui's sdks/ (dotnet, go, java,
    // php, python, ruby, rust, typescript), which talk to the JoobQUI SDK gateway (/api/v1/sdk).
    headline: 'Type-safe job queues & durable workflows.',
    subheadline:
      'Start with open-source Redis queues in Crystal, and run workers in Python, TypeScript, Ruby, Go, Rust, Java, PHP or .NET through the SDK gateway of a self-hosted JoobQUI. Scale to event-sourced sagas, deterministic replay and a real-time operator console.',
    primary: { label: 'Quickstart Guide', href: '/docs/quickstart.html' },
    secondary: { label: 'Explore JoobQUI Console', href: '#console' },
  },
  trust: [
    // joobqui runs next to your workers and reads the same Redis (the self-hosted product).
    // Only the licence check-in leaves the network (docs/site/evaluate/architecture.md): say so, never "no telemetry".
    { icon: 'server', label: 'Self-hosted', detail: 'Jobs, workers and data stay in your network; only a licence check-in leaves it.' },
    // shard.yml: license: MIT.
    { icon: 'scale', label: 'MIT core', detail: 'The JoobQ queue is open source.' },
    // joobqui: viewer/operator/admin roles, OpenID Connect sign-on, TOTP two-factor.
    { icon: 'key', label: 'RBAC · SSO · TOTP', detail: 'Three roles, OpenID Connect, two-factor.' },
    // joobqui: an audit row for every state change, exportable to CSV / JSON.
    { icon: 'log', label: 'Audit log', detail: 'A row for every state change.' },
  ],
  guaranteesHeading: { eyebrow: 'Engineering guarantees', title: 'Architecture specs, not adjectives' },
  guarantees: [
    {
      // docs/site/develop/encryption.md: AES-256-GCM, `encrypted_property` (Crystal), `encrypted_fields` (SDKs), keys in
      // JOOBQUI_PAYLOAD_KEYS (first seals, all open). Core.
      label: 'Encryption',
      title: 'AES-256-GCM field-level sealing',
      detail: 'Chosen job fields are sealed before they are stored: at rest in Redis, backups, dead letters and the console. Key rotation built in.',
      specs: ['encrypted_property', 'encrypted_fields', 'JOOBQUI_PAYLOAD_KEYS'],
      tone: 'accent',
    },
    {
      // Crystal on the joobq / joobq_pro shards; sdks/<lang> for the 8 others, through /api/v1/sdk.
      label: 'Worker ecosystem',
      title: 'Crystal native + 8 SDK languages',
      detail: 'Python, TypeScript, Go, Rust, Ruby, Java, PHP and .NET workers long-poll the SDK gateway; they never hold Redis credentials.',
      specs: ['joobq', 'joobq_pro', '/api/v1/sdk'],
      tone: 'pro',
    },
    {
      // Api::Role viewer/operator/admin, Api::Sso (OIDC, PKCE), Api::Mfa (TOTP), the audit recorder (every non-GET call).
      label: 'Auth & governance',
      title: '3-role RBAC · OIDC SSO · TOTP',
      detail: 'viewer, operator and admin enforced on every route; OpenID Connect single sign-on, TOTP two-factor and an audit row for every state change.',
      specs: ['viewer', 'operator', 'admin', 'audit log'],
      tone: 'ok',
    },
    {
      // deploy/selfhosted.compose.yml: app, migrate, postgres; redis under the `redis` profile, caddy under `https`.
      label: 'Deployment',
      title: 'One docker compose stack',
      detail: 'The server and PostgreSQL, with Redis (bundled or your own) and Caddy for HTTPS as optional profiles. Settings and licence persist in a /data volume.',
      specs: ['selfhosted.compose.yml', '--profile redis', '--profile https'],
      tone: 'warn',
    },
  ],
  footerTagline: 'Open source core · Self-hosted console',
  footer: [
    {
      heading: 'Product',
      links: [
        { label: 'Features', href: '/#features' },
        { label: 'Console', href: '/#console' },
        { label: 'Pricing', href: '/#pricing' },
        { label: 'FAQ', href: '/#faq' },
      ],
    },
    {
      heading: 'Docs',
      links: [
        { label: 'Quickstart', href: '/docs/quickstart.html' },
        { label: 'Configuration', href: '/docs/reference/configuration.html' },
        { label: 'REST API & metrics', href: '/docs/reference/rest-api.html' },
        { label: 'Architecture', href: '/docs/evaluate/architecture.html' },
        { label: 'Self-hosted', href: '/docs/operate/' },
      ],
    },
    {
      heading: 'Console',
      links: [
        { label: 'Licence portal', href: controlPlaneUrl },
        { label: 'Worker SDKs', href: '/#sdks' },
      ],
    },
    {
      heading: 'Legal',
      links: [
        { label: 'Terms of Service', href: '/terms' },
        { label: 'Privacy Policy', href: '/privacy' },
      ],
    },
  ],
  copyright: 'JoobQ is MIT licensed. JoobQ Pro is commercial software.',
  notFound: {
    title: 'Page not found',
    body: 'That page does not exist, or it moved.',
    home: 'Home',
    docs: 'Documentation',
  },
};
