// The product's pages (src/pages/<slug>.astro). Each entry is the page's <title> and meta description, and the
// teaser the page before it closes with (PageCta.astro). `anchor` is the id the section has on its page.

import { languageCount, sdkNames } from './languages';

export interface SitePage {
  slug: 'features' | 'languages' | 'workflows' | 'console' | 'comparison' | 'pricing';
  /** The nav label. */
  label: string;
  /** <title>, before " · JoobQ". */
  title: string;
  description: string;
  anchor: string;
  teaser: { title: string; body: string; link: string };
}

export const pages: SitePage[] = [
  {
    slug: 'features',
    label: 'Features',
    title: 'Features: typed jobs, retries, schedules and sealed arguments',
    description: 'What the open-source JoobQ queue does: typed jobs, retries with backoff, dead letters, delayed and cron jobs, throttling and AES-256-GCM job fields. JoobQ Pro adds metrics, batches and limits.',
    anchor: 'features',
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
    description: `Crystal runs natively on the JoobQ shard; ${sdkNames} workers use thin MIT SDKs over the SDK gateway of a self-hosted JoobQUI. Install lines for each.`,
    anchor: 'sdks',
    teaser: {
      title: `Workers in ${languageCount.totalWord} languages`,
      body: `Crystal runs natively. ${sdkNames} use thin SDKs over the gateway, and never touch Redis.`,
      link: 'Install an SDK',
    },
  },
  {
    slug: 'workflows',
    label: 'Workflows',
    title: 'Workflows: sagas with compensation, signals and replay',
    description: 'JoobQ Pro runs durable workflows on your own Redis: sagas that undo finished steps when a later one fails, signals, timers, queries, child workflows, replay and worker build ids.',
    anchor: 'workflows',
    teaser: {
      title: 'Sagas that undo what they started',
      body: 'When a step fails for good, JoobQ Pro undoes the steps that already finished. Every run is an event history in your own Redis.',
      link: 'See how workflows run',
    },
  },
  {
    slug: 'console',
    label: 'Console',
    title: 'Console: the self-hosted JoobQUI operator console',
    description: 'JoobQUI runs in your network: live queue metrics, jobs and dead letters, workflow histories with time travel, schedules, alerts, roles, two-factor and an audit log.',
    anchor: 'console',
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
    description: 'A feature by feature table of what JoobQ, JoobQ Pro (both open source) and the self-hosted JoobQUI server each give you.',
    anchor: 'comparison',
    teaser: {
      title: 'What each product gives you',
      body: 'One table: the queue, JoobQ Pro and the JoobQUI server, feature by feature.',
      link: 'Compare them',
    },
  },
  {
    slug: 'pricing',
    label: 'Pricing',
    title: 'Pricing: free and MIT licensed, with paid support by contact',
    description: 'JoobQ, JoobQ Pro, the worker SDKs and the self-hosted JoobQUI server are free and MIT licensed: no plans, no licence key, nothing counted. Paid support is arranged by email.',
    anchor: 'pricing',
    teaser: {
      title: 'Free to run',
      body: 'The queue, JoobQ Pro, the SDKs and the JoobQUI server are MIT licensed and cost nothing. Paid support is arranged by email.',
      link: 'See what is free',
    },
  },
];

export const page = (slug: SitePage['slug']): SitePage => pages.find((p) => p.slug === slug)!;

/** The page after `slug` in the navigation (the last wraps to the first), for the "Next" link that closes a page. */
export const nextPage = (slug: SitePage['slug']): SitePage => pages[(pages.findIndex((p) => p.slug === slug) + 1) % pages.length];
