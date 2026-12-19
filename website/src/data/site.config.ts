// Site-wide settings: names, links, navigation, the announcement banner and the hero copy.
// Components read everything from here; change copy in this file, not in a component.

import legalDocs from '../legal/docs.json';
import { legalConfig } from '../legal/legal-config.mjs';
import { languageCount, sdkNames } from './languages';
import { repositoryVersions } from '../lib/versions.mjs';

export interface NavLink {
  label: string;
  /** A site path ("/pricing", "/docs/"); it gets the base prefix. */
  href: string;
}

export interface Announcement {
  enabled: boolean;
  /**
   * Short text; keep it under ~90 characters so it fits on one line on a laptop. `{core}`, `{crystal}` and `{sdk}`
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
  /** At most eight words. */
  headline: string;
  subheadline: string;
  primary: Cta;
  /** The one command the hero offers to copy, and the line under it. */
  command: string;
  commandNote: string;
  commandLink: Cta;
}

/** A card of the "Engineering guarantees" bar of the Features page: a fact with the code or file that backs it. */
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
  /** The address the support card of the pricing page and every "contact us" link write to. */
  contactUrl: string;
  /** The open-source repository: the navbar's plain link. */
  github: { label: string; href: string };
  versions: { core: string; crystal: string; sdk: string };
  /** The links of the header, in order. */
  nav: NavLink[];
  /** The pages the header leaves out; the phone menu lists them after `nav`. */
  navMore: NavLink[];
  navCta: Cta;
  announcement: Announcement;
  hero: HeroCopy;
  /** Only claims the source backs: no certifications, SLAs, customer logos or tamper-proof audit. */
  guaranteesHeading: { eyebrow: string; title: string };
  guarantees: Guarantee[];
  footer: { heading: string; links: NavLink[] }[];
  copyright: string;
  /** The company's legal name, from src/legal/legal-config.mjs. */
  legalName: string;
  /** "© <year> <legal name>", shown in the footer. */
  copyrightLine: string;
  notFound: { title: string; body: string; home: string; docs: string };
}

export const site: SiteConfig = {
  name: 'JoobQ',
  title: `JoobQ: job queues and durable workflows for ${languageCount.total} languages, first-class in Crystal`,
  description:
    `Background jobs and durable sagas on your own Redis: open-source queues for Crystal, worker SDKs for ${languageCount.sdks} more languages, and a self-hosted console. All of it is free and MIT licensed.`,
  // An alias of support@joobq.io (confirmed by the owner, 2026-11-18). Nothing is sold on the site: this is where a
  // team asks for paid support or help with a deployment (the support card of src/data/pricing.ts).
  contactUrl: 'mailto:sales@joobq.io',
  // core is the joobq release joobqui is built on (shard.lock), JoobQ Pro included: Pro is part of that shard and has
  // no version of its own. sdk is joobqui's own version (shard.yml), which every SDK in sdks/ carries. Both are read
  // from those files at build time (src/lib/versions.mjs). crystal is the floor joobq declares (joobqui itself builds
  // with >= 1.22.2).
  versions: { ...repositoryVersions, crystal: '1.22.0' },
  // The open-source queue. Plain text in the header: the site is static, so it shows no star count.
  github: { label: 'GitHub', href: 'https://github.com/azutoolkit/joobq' },
  // The product first (one page each: src/pages/<name>.astro, headed by src/data/pages.ts), then the price and the
  // documentation.
  nav: [
    { label: 'Features', href: '/features' },
    { label: 'Workflows', href: '/workflows' },
    { label: 'Console', href: '/console' },
    { label: 'Pricing', href: '/pricing' },
    { label: 'Docs', href: '/docs/' },
    // The published measurements (docs/site/operate/scale/benchmarks.md), the source of the home page's figures.
    { label: 'Benchmarks', href: '/docs/operate/scale/benchmarks.html' },
  ],
  // The two pages the header has no room for; the phone menu lists them after `nav`, and the footer's Product column too.
  navMore: [
    { label: 'Languages', href: '/languages' },
    { label: 'Comparison', href: '/comparison' },
  ],
  navCta: { label: 'Get Started', href: '/docs/quickstart.html' },
  announcement: {
    enabled: true,
    // Never type a version here: {sdk} is the `version:` of shard.yml (the server's and every SDK's number), filled when the
    // site is built, so the banner follows a release with no edit (tests/versions.test.mjs, scripts/check-banner.mjs).
    // {sdk} is drawn as "v" and the version. The typed workflow DSL is still what joobq's docs/reference/workflow-dsl.md
    // calls an "authoring API preview".
    text: 'JoobQ SDKs updated to {sdk}. Typed workflow DSL: authoring preview.',
    linkLabel: 'Build your first workflow',
    href: '/docs/develop/workflows/',
  },
  hero: {
    // The languages are languages.ts: Crystal (the joobq shard, JoobQ Pro included) plus the SDKs in joobqui's sdks/, which
    // talk to the JoobQUI SDK gateway (/api/v1/sdk). No number in the headline: the measured ones are in the strip
    // under the hero, each with its conditions (src/data/benchmarks.ts).
    // "Any language": the SDKs above, and the gateway's HTTP API (/api/v1/sdk) for the rest.
    headline: 'Background jobs and sagas in any language.',
    // The queue (JoobQ Pro included), the SDKs and the JoobQUI server are MIT licensed (the LICENSE of each repository);
    // the server needs no licence key. The hero's one button is the quickstart, whose first step is the command below.
    subheadline: `JoobQ runs queues, retries and sagas with compensations on your own Redis. Write workers in Crystal or ${languageCount.sdks} other languages and watch every run from a console you host. The queue, the SDKs and the console are free and MIT licensed.`,
    primary: { label: 'Start the quickstart', href: '/docs/quickstart.html' },
    // frontend/utils/links.ts SELF_HOSTED_RUN: the one-container start the console's own pages name. The server
    // starts on its setup page, which asks for the Redis and PostgreSQL to use (docs/site/quickstart.md).
    command: 'docker run -d -p 4000:4000 -v joobqui-data:/data ghcr.io/azutoolkit/joobqui-selfhosted:latest',
    commandNote: 'One container. Its setup page asks for your Redis and PostgreSQL.',
    // docs/site/operate/deploy/compose.md: the Compose file with the server, PostgreSQL and Redis.
    commandLink: { label: 'Or the Compose file with both', href: '/docs/operate/deploy/compose.html' },
  },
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
      // Crystal on the joobq shard (`require "joobq/pro"` for JoobQ Pro); sdks/<lang> for the others, through /api/v1/sdk.
      label: 'Worker ecosystem',
      title: `Crystal native + ${languageCount.sdks} SDK languages`,
      detail: `${sdkNames} workers long-poll the SDK gateway; they never hold Redis credentials.`,
      specs: ['joobq', 'joobq/pro', '/api/v1/sdk'],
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
      // deploy/selfhosted.compose.yml: app, postgres and redis always; caddy under the `https` profile. The server
      // applies its own migrations at start (no migrate service).
      label: 'Deployment',
      title: 'One docker compose stack',
      detail: 'The server, PostgreSQL and Redis in one file, with Caddy for HTTPS as an optional profile. Connection settings and generated secrets persist in a /data volume.',
      specs: ['selfhosted.compose.yml', '--profile https', '/data'],
      tone: 'warn',
    },
  ],
  footer: [
    {
      heading: 'Product',
      links: [
        { label: 'Features', href: '/features' },
        { label: 'Languages', href: '/languages' },
        { label: 'Workflows', href: '/workflows' },
        { label: 'Console', href: '/console' },
        { label: 'Comparison', href: '/comparison' },
        { label: 'Pricing', href: '/pricing' },
      ],
    },
    {
      heading: 'SDKs',
      links: [
        { label: 'Install an SDK', href: '/docs/develop/' },
        { label: 'Jobs', href: '/docs/develop/jobs.html' },
        { label: 'Workflows', href: '/docs/develop/workflows/' },
        { label: 'Sagas and compensation', href: '/docs/develop/workflows/sagas.html' },
        { label: 'Encrypted fields', href: '/docs/develop/encryption.html' },
      ],
    },
    {
      heading: 'Resources',
      links: [
        { label: 'Quickstart', href: '/docs/quickstart.html' },
        { label: 'Architecture', href: '/docs/evaluate/architecture.html' },
        { label: 'Benchmarks', href: '/docs/operate/scale/benchmarks.html' },
        { label: 'REST API & metrics', href: '/docs/reference/rest-api.html' },
        { label: 'Changelog', href: '/docs/operate/changelog.html' },
        { label: 'Error codes', href: '/errors' },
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
  copyright: 'JoobQ, JoobQ Pro and JoobQUI are MIT licensed.',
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
