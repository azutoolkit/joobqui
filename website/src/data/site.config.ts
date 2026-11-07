// Site-wide settings: names, links, navigation, the announcement banner and the hero copy.
// Components read everything from here; change copy in this file, not in a component.

export interface NavLink {
  label: string;
  /** In-page anchor ("#pricing") or a site path ("/docs"). Site paths get the base prefix. */
  href: string;
}

export interface Announcement {
  enabled: boolean;
  /** Short text; keep it under ~90 characters so it fits on one line on a laptop. */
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

export interface DocsSection {
  /** A section of the JoobQ book (tutorials, how-to, reference, explanation) or of src/docs/ (src/lib/site-docs.ts). */
  dir: string;
  label: string;
  blurb: string;
}

/** A short fact the product backs, shown in the hero and the footer. */
export interface TrustCue {
  label: string;
  detail: string;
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
  versions: { core: string; pro: string; crystal: string };
  products: Product[];
  nav: NavLink[];
  navCta: Cta;
  announcement: Announcement;
  hero: HeroCopy;
  /** Only claims the source backs: no certifications, SLAs, customer logos or tamper-proof audit. */
  trust: TrustCue[];
  /** The console-style mono line in the footer. */
  footerTagline: string;
  docsSections: DocsSection[];
  footer: { heading: string; links: NavLink[] }[];
  copyright: string;
  /** Labels used by the docs layout. */
  docsUi: {
    indexTitle: string;
    indexDescription: string;
    menu: string;
    overview: string;
    previous: string;
    next: string;
    onThisPage: string;
  };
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
    { label: 'Docs', href: '/docs' },
  ],
  navCta: { label: 'Get Started', href: '/docs/tutorials/01-first-10-minutes' },
  announcement: {
    enabled: true,
    // joobq-pro v0.4.1 (shard.yml, joobqui shard.lock); its README still calls the typed Crystal DSL "an additive authoring
    // preview" (available since v0.2.2).
    text: 'JoobQ Pro 0.4.1 runs on JoobQ 0.5.6. Typed Crystal workflow DSL: authoring preview.',
    linkLabel: 'Build your first workflow',
    href: '/docs/tutorials/02-your-first-durable-workflow',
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
    primary: { label: 'Quickstart Guide', href: '/docs/tutorials/01-first-10-minutes' },
    secondary: { label: 'Explore JoobQUI Console', href: '#console' },
  },
  trust: [
    // joobqui runs next to your workers and reads the same Redis (self-hosted and agent products).
    { label: 'Self-hosted', detail: 'Workers and Redis stay in your infrastructure.' },
    // shard.yml: license: MIT.
    { label: 'MIT core', detail: 'The JoobQ queue is open source.' },
    // joobqui: viewer/operator/admin roles, OpenID Connect sign-on, TOTP two-factor.
    { label: 'RBAC · SSO · TOTP', detail: 'Three roles, OpenID Connect, two-factor.' },
    // joobqui: an audit row for every state change, exportable to CSV / JSON.
    { label: 'Audit log', detail: 'A row for every state change.' },
  ],
  footerTagline: 'Open source core · Self-hosted console',
  docsSections: [
    { dir: 'tutorials', label: 'Tutorials', blurb: 'Learn by doing, start to finish.' },
    { dir: 'how-to', label: 'How-To Guides', blurb: 'Steps for one task in production.' },
    { dir: 'reference', label: 'Reference', blurb: 'Exact names, flags, routes and roles.' },
    { dir: 'explanation', label: 'Explanation', blurb: 'How it works and why.' },
    // The website's own sections (src/docs/<dir>/, src/lib/site-docs.ts).
    { dir: 'self-hosted', label: 'Self-hosted', blurb: 'Install, license, configure, upgrade and run your own JoobQUI server.' },
    { dir: 'control-plane', label: 'Control plane', blurb: 'The JoobQ portal: your organization, licences, deployments and keys.' },
  ],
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
        { label: 'Quickstart', href: '/docs/tutorials/01-first-10-minutes' },
        { label: 'Configuration', href: '/docs/reference/configuration-and-env-vars' },
        { label: 'REST API & metrics', href: '/docs/reference/api-and-webhooks' },
        { label: 'Architecture', href: '/docs/explanation/application-architecture' },
        { label: 'Self-hosted', href: '/docs/self-hosted' },
        { label: 'Control plane', href: '/docs/control-plane' },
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
  docsUi: {
    indexTitle: 'Documentation',
    indexDescription: 'Tutorials, how-to guides, reference and explanation for JoobQ, JoobQ Pro and the JoobQUI console.',
    menu: 'Documentation menu',
    overview: 'Overview',
    previous: 'Previous',
    next: 'Next',
    onThisPage: 'On this page',
  },
  notFound: {
    title: 'Page not found',
    body: 'That page does not exist, or it moved.',
    home: 'Home',
    docs: 'Documentation',
  },
};
