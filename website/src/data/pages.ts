// The pages of the navigation: one per nav item (src/pages/<slug>.astro). Each entry is the page's <title> and meta
// description, and its card on the home page (HomeTeasers.astro). `anchor` is the id the section had on the old
// one-page site, kept on the home card so links to /#pricing and the like still land.

import { languageCount, sdkNames } from './languages';

export interface SitePage {
  slug: 'features' | 'languages' | 'workflows' | 'console' | 'comparison' | 'pricing';
  /** The nav label. */
  label: string;
  /** <title>, before " · JoobQ". */
  title: string;
  description: string;
  anchor: string;
  icon: 'layers' | 'code' | 'workflow' | 'monitor' | 'columns' | 'tag';
  tone: 'accent' | 'pro' | 'ok';
  teaser: { title: string; body: string; link: string };
}

export const homeHeading = {
  eyebrow: 'Explore',
  title: 'Each part, on its own page',
  intro: 'The queue, the languages it speaks, the workflow engine, the console that operates them, and what it all costs.',
};

export const pages: SitePage[] = [
  {
    slug: 'features',
    label: 'Features',
    title: 'Features: typed jobs, retries, schedules and sealed arguments',
    description: 'What the open-source JoobQ queue does: typed jobs, retries with backoff, dead letters, delayed and cron jobs, throttling and AES-256-GCM job fields. JoobQ Pro adds metrics, batches and limits.',
    anchor: 'features',
    icon: 'layers',
    tone: 'accent',
    teaser: {
      title: 'Background jobs, native in Crystal',
      body: 'Typed jobs on Redis with retries, dead letters, delayed and cron schedules, throttling and sealed arguments.',
      link: 'See the features',
    },
  },
  {
    slug: 'languages',
    label: 'Languages',
    title: `Languages: workers in ${languageCount.total} languages`,
    description: `Crystal runs natively on the JoobQ shards; ${sdkNames} workers use thin MIT SDKs over the SDK gateway of a self-hosted JoobQUI. Install lines for each.`,
    anchor: 'sdks',
    icon: 'code',
    tone: 'accent',
    teaser: {
      title: `Workers in ${languageCount.totalWord} languages`,
      body: `Crystal runs natively. ${sdkNames} use thin SDKs over the gateway, and never touch Redis.`,
      link: 'Install an SDK',
    },
  },
  {
    slug: 'workflows',
    label: 'Workflows',
    title: 'Workflows: sagas, signals and deterministic replay',
    description: 'JoobQ Pro is an event-sourced workflow engine on the same queues: sagas with compensation, signals, timers, queries, child workflows, replay and worker build ids.',
    anchor: 'workflows',
    icon: 'workflow',
    tone: 'pro',
    teaser: {
      title: 'Durable workflows that replay',
      body: 'JoobQ Pro keeps every state change in an append-only history: sagas with compensation, signals, timers and replay.',
      link: 'See how workflows run',
    },
  },
  {
    slug: 'console',
    label: 'Console',
    title: 'Console: the self-hosted JoobQUI operator console',
    description: 'JoobQUI runs in your network: live queue metrics, jobs and dead letters, workflow histories with time travel, schedules, alerts, roles, two-factor and an audit log.',
    anchor: 'console',
    icon: 'monitor',
    tone: 'ok',
    teaser: {
      title: 'An operator console in your network',
      body: 'Live queues, dead-letter triage, workflow history, alerts, roles and an audit log. Self-hosted: your data stays yours.',
      link: 'Tour the console',
    },
  },
  {
    slug: 'comparison',
    label: 'Comparison',
    title: 'Comparison: JoobQ, JoobQ Pro and JoobQUI',
    description: 'A feature by feature table of what the open-source JoobQ queue, the JoobQ Pro shard and the self-hosted JoobQUI server each give you.',
    anchor: 'comparison',
    icon: 'columns',
    tone: 'accent',
    teaser: {
      title: 'What each product gives you',
      body: 'One table: the open-source queue, JoobQ Pro and the JoobQUI server, feature by feature.',
      link: 'Compare them',
    },
  },
  {
    slug: 'pricing',
    label: 'Pricing',
    title: 'Pricing: free open-source core, licensed console',
    description: 'JoobQ is free and MIT licensed. Pro and Enterprise license the self-hosted JoobQUI server per deployment, and include JoobQ Pro.',
    anchor: 'pricing',
    icon: 'tag',
    tone: 'ok',
    teaser: {
      title: 'Free to start, licensed per deployment',
      body: 'The queue and the SDKs are free. A paid plan licenses the JoobQUI server and includes JoobQ Pro.',
      link: 'See the plans',
    },
  },
];

export const page = (slug: SitePage['slug']): SitePage => pages.find((p) => p.slug === slug)!;

/** The page after `slug` in the navigation (the last wraps to the first), for the "Next" link that closes a page. */
export const nextPage = (slug: SitePage['slug']): SitePage => pages[(pages.findIndex((p) => p.slug === slug) + 1) % pages.length];
