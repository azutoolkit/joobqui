// Site-wide settings: names, links, navigation, the announcement banner and the hero copy.
// Components read everything from here; change copy in this file, not in a component.

import legalDocs from '../legal/docs.json';
import { legalConfig } from '../legal/legal-config.mjs';
import { languageCount, sdkNames, sdkNamesOr } from './languages';
import { repositoryVersions } from '../lib/versions.mjs';

export interface NavLink {
  label: string;
  /** A site path ("/pricing", "/docs/"); it gets the base prefix. */
  href: string;
}

export interface Announcement {
  enabled: boolean;
  /**
   * Short text; keep it under ~90 characters so it fits on one line on a laptop. `{core}`, `{pro}`, `{crystal}` and
   * `{sdk}` are replaced by the matching entry of `versions`, drawn as a mono version tag.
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
  versions: { core: string; pro: string; crystal: string; sdk: string };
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
  /** The company's legal name, from src/legal/legal-config.mjs. */
  legalName: string;
  /** "© <year> <legal name>", shown in the footer. */
  copyrightLine: string;
  notFound: { title: string; body: string; home: string; docs: string };
}

// The control plane (Dockerfile, `joobqui-control-plane`) serves its console under /ui/ (NUXT_APP_BASE_URL=/ui/,
// `/` redirects there: src/handlers/control_plane/http.cr). The console has no separate login route: for a
// signed-out visitor frontend/console/app.vue renders the sign-in form at the console root.
// Its final address is app.joobq.io (render.yaml `domains`), also the Authly issuer in every licence key.
export const controlPlaneUrl = 'https://app.joobq.io/ui/';
/** Opens the portal's sign-up form with a plan and a billing period chosen (frontend/console/app.vue reads `signup`, `plan` and `billing`). */
export const signUpUrl = (plan: 'pro', billing: 'monthly' | 'yearly'): string => `${controlPlaneUrl}?signup=1&plan=${plan}&billing=${billing}`;

export const site: SiteConfig = {
  name: 'JoobQ',
  title: `JoobQ: job queues and durable workflows for ${languageCount.total} languages, first-class in Crystal`,
  description:
    `Open-source Redis job queues for Crystal, worker SDKs for ${languageCount.sdks} more languages, durable workflows and sagas with JoobQ Pro, and JoobQUI, a self-hosted operator console.`,
  controlPlaneUrl,
  controlPlaneLogin: 'Licence portal',
  // An alias of support@joobq.io (confirmed by the owner, 2026-11-18); the console's NUXT_PUBLIC_SALES_URL uses the same address.
  contactUrl: 'mailto:sales@joobq.io',
  // core and pro are the joobq and joobq_pro releases joobqui is built on (shard.lock); sdk is joobqui's own version
  // (shard.yml), which every SDK in sdks/ carries. All three are read from those files at build time
  // (src/lib/versions.mjs). crystal is the floor joobq and joobq_pro declare (joobqui itself builds with >= 1.22.2).
  versions: { ...repositoryVersions, crystal: '1.22.0' },
  products: [
    { id: 'oss', name: 'JoobQ' },
    { id: 'pro', name: 'JoobQ Pro' },
    { id: 'console', name: 'JoobQUI' },
  ],
  nav: [
    // One page each (src/pages/<name>.astro, headed by src/data/pages.ts).
    { label: 'Features', href: '/features' },
    { label: 'Languages', href: '/languages' },
    { label: 'Workflows', href: '/workflows' },
    { label: 'Console', href: '/console' },
    { label: 'Comparison', href: '/comparison' },
    { label: 'Pricing', href: '/pricing' },
    { label: 'Docs', href: '/docs/' },
  ],
  navCta: { label: 'Get Started', href: '/docs/quickstart.html' },
  announcement: {
    enabled: true,
    // Never type a version here: {sdk} is the `version:` of shard.yml (the server's and every SDK's number), filled when the
    // site is built, so the banner follows a release with no edit (tests/versions.test.mjs, scripts/check-banner.mjs).
    // {sdk} is drawn as "v" and the version. The typed workflow DSL is still what joobq-pro's README calls "an additive authoring
    // preview" (available since v0.2.2).
    text: 'JoobQ SDKs updated to {sdk}. Typed workflow DSL: authoring preview.',
    linkLabel: 'Build your first workflow',
    href: '/docs/develop/workflows/',
  },
  hero: {
    eyebrow: 'Open source core · Pro workflows · Self-hosted console',
    // The brief asked for "Sub-Millisecond ..."; the repository's measurements do not back a
    // sub-millisecond claim (design/implementation-validation.md), so the headline names no number.
    // The languages are languages.ts: Crystal (the joobq / joobq_pro shards) plus the SDKs in joobqui's sdks/, which
    // talk to the JoobQUI SDK gateway (/api/v1/sdk).
    headline: 'Type-safe job queues & durable workflows.',
    subheadline:
      `Start with open-source Redis queues in Crystal, and run workers in ${sdkNamesOr} through the SDK gateway of a self-hosted JoobQUI. Scale to event-sourced sagas, deterministic replay and a real-time operator console.`,
    primary: { label: 'Quickstart Guide', href: '/docs/quickstart.html' },
    secondary: { label: 'Explore JoobQUI Console', href: '/console' },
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
      // Crystal on the joobq / joobq_pro shards; sdks/<lang> for the others, through /api/v1/sdk.
      label: 'Worker ecosystem',
      title: `Crystal native + ${languageCount.sdks} SDK languages`,
      detail: `${sdkNames} workers long-poll the SDK gateway; they never hold Redis credentials.`,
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
        { label: 'Features', href: '/features' },
        { label: 'Workflows', href: '/workflows' },
        { label: 'Comparison', href: '/comparison' },
        { label: 'Pricing', href: '/pricing' },
        { label: 'FAQ', href: '/pricing#faq' },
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
        { label: 'Changelog', href: '/docs/operate/changelog.html' },
      ],
    },
    {
      heading: 'Console',
      links: [
        { label: 'Console tour', href: '/console' },
        { label: 'Licence portal', href: controlPlaneUrl },
        { label: 'Worker SDKs', href: '/languages' },
      ],
    },
    {
      heading: 'Legal',
      // Every policy listed in src/legal/docs.json (footer: true), in that order, then the security brief in the docs
      // and the support address. tests/legal-footer.test.mjs fails when a legal page exists that this list does not link.
      links: [
        ...legalDocs.filter((doc) => doc.footer).map((doc) => ({ label: doc.title, href: `/${doc.slug}` })),
        { label: 'Security', href: '/docs/evaluate/security-and-reliability.html' },
        { label: legalConfig.supportEmail, href: `mailto:${legalConfig.supportEmail}` },
      ],
    },
  ],
  copyright: 'JoobQ OSS is MIT licensed. JoobQ Pro and JoobQUI are commercial software.',
  // The company behind the site, from the legal pages' one setting; the year is the build's.
  legalName: legalConfig.companyName,
  copyrightLine: `© ${new Date().getFullYear()} ${legalConfig.companyName}`,
  notFound: {
    title: 'Page not found',
    body: 'That page does not exist, or it moved.',
    home: 'Home',
    docs: 'Documentation',
  },
};
