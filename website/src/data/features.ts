import { retry } from './retry';
import { languageCount, jobsOnlyNote } from './languages';

// The three-pillar ecosystem strip and the feature grid. Every claim here is backed by the
// source of the product it names; keep it that way when adding rows.

export type Edition = 'oss' | 'pro' | 'console';

/** Icon names from lucide (https://lucide.dev/icons). Add a name to ICONS in FeatureGrid.astro to use it. */
export type IconName =
  | 'layers'
  | 'workflow'
  | 'monitor'
  | 'repeat'
  | 'clock'
  | 'lock'
  | 'gauge'
  | 'git-branch'
  | 'history'
  | 'shield'
  | 'bell'
  | 'activity'
  | 'users'
  | 'archive'
  | 'search'
  | 'server';

export interface Pillar {
  edition: Edition;
  name: string;
  tag: string;
  summary: string;
  points: string[];
  cta: { label: string; href: string };
}

export interface Feature {
  edition: Edition;
  icon: IconName;
  title: string;
  body: string;
}

export interface FeatureSection {
  /** The section's id (and the page it heads: /features, /workflows). */
  id: string;
  eyebrow: string;
  title: string;
  intro: string;
  features: Feature[];
}

export const editionLabels: Record<Edition, string> = {
  oss: 'JoobQ · OSS',
  pro: 'JoobQ Pro',
  console: 'JoobQUI',
};

export interface SectionHeading {
  eyebrow: string;
  title: string;
  intro?: string;
}

export const pillarsHeading: SectionHeading = {
  eyebrow: 'One ecosystem, three steps',
  title: 'Start with the open-source queue. Add what you need when you need it.',
};

export const pillars: Pillar[] = [
  {
    edition: 'oss',
    name: 'JoobQ',
    tag: 'Open source · MIT',
    summary: 'Redis-backed job queues, native to Crystal, with typed jobs and nothing else to run.',
    points: [
      'Typed `JoobQ::Job` structs, per-queue workers and throttles',
      `${retry.Adjective} retries and a dead-letter set`,
      'Delayed, recurring and cron jobs',
      'AES-256-GCM `encrypted_property` job fields',
      'A REST management API, off by default, behind bearer tokens',
    ],
    cta: { label: 'Quickstart', href: '/docs/quickstart.html' },
  },
  {
    edition: 'pro',
    name: 'JoobQ Pro',
    tag: 'Commercial shard · Pro key',
    summary: 'A durable workflow engine and production extensions on top of the same queues. Every Pro feature checks a Pro key.',
    points: [
      'Workflows whose state is a fold of an append-only Redis history',
      'Sagas: compensations run newest first on failure or cancel',
      'Signals, timers, queries, child workflows, continue-as-new; updates and scopes in Crystal',
      'Deterministic replay, versioning gates and worker build ids',
      'Batches with callbacks, unique jobs, rate limits, metrics and alerting',
    ],
    cta: { label: 'First workflow', href: '/docs/develop/workflows/' },
  },
  {
    edition: 'console',
    name: 'JoobQUI',
    tag: 'Self-hosted console · licensed',
    summary: 'An operator console and SDK gateway you run next to your workers, with your data in your database. Licensed through the portal: Sign in with JoobQ once, no key to paste.',
    points: [
      'Live KPIs, queues, jobs and dead letters over a WebSocket stream',
      'Workflow graph, event history with time travel, bulk actions',
      'Viewer / operator / admin roles, API tokens and an audit log',
      'TOTP two-factor and OpenID Connect single sign-on',
      `The SDK gateway for workers in ${languageCount.sdks} more languages, \`/metrics\` and an OpenAPI 3.1 \`/api/v1\``,
    ],
    cta: { label: 'Deploy it', href: '/docs/operate/' },
  },
];

export const featureSections: FeatureSection[] = [
  {
    id: 'features',
    eyebrow: 'Queues',
    title: 'Background jobs, native in Crystal',
    intro:
      `In Crystal, jobs are structs checked by the compiler. JoobQ keeps them in Redis, runs them on fibers, and stops cleanly on SIGTERM. Workers in the other ${languageCount.sdks} languages reach the same queues through the SDK gateway of a self-hosted JoobQUI: they long-poll it over HTTPS and never connect to Redis.`,
    features: [
      {
        edition: 'oss',
        icon: 'layers',
        title: 'Typed jobs and queues',
        body: 'Include `JoobQ::Job`, implement `perform`, register a queue with a worker count. Arguments are JSON-serialized, and each job class publishes a JSON schema for the REST API.',
      },
      {
        edition: 'oss',
        icon: 'repeat',
        title: 'Retries and dead letters',
        body: `Three retries by default with ${retry.noun}; exhausted jobs move to the dead-letter set with their error context, ready to redrive. Delivery is at least once: after a crash a job can run again, so write jobs that are safe to repeat.`,
      },
      {
        edition: 'oss',
        icon: 'clock',
        title: 'Delayed, recurring and cron',
        body: '`delay(for:)`, `enqueue_at`, `schedule(every:)` and a `scheduler` block with `cron` and `every`, evaluated in a time zone.',
      },
      {
        edition: 'oss',
        icon: 'gauge',
        title: 'Throttling and graceful drain',
        body: 'Per-queue `throttle: {limit:, period:}`, applied when a worker claims a job. `JoobQ.forge` traps SIGTERM, finishes running jobs and puts back what outlives the deadline.',
      },
      {
        edition: 'oss',
        icon: 'lock',
        title: 'Sealed job arguments',
        body: '`encrypted_property` stores chosen fields as AES-256-GCM sealed strings bound to the job class and field, with key rotation.',
      },
      {
        edition: 'pro',
        icon: 'activity',
        title: 'Metrics, batches and limits',
        body: 'Pro adds latency percentiles, alert rules, batches with completion callbacks (Crystal and the SDKs), unique jobs (enqueue deduplication while a lock is held), per-key rate limiting and cooperative job timeouts. The open-source queue has neither deduplication nor an execution timeout.',
      },
    ],
  },
  {
    id: 'workflows',
    eyebrow: 'Workflows · JoobQ Pro',
    title: 'Durable workflows that replay, not just retry',
    intro:
      `A workflow is a declared graph of steps. Every state change is an event appended to its history in Redis by one Lua script, so a crashed worker loses nothing Redis kept. Crystal workflows run on the engine directly; workflows written with the SDKs are conducted by the same engine on the server, which sends each step to a worker as its own leased task. ${jobsOnlyNote}`.trim(),
    features: [
      {
        edition: 'pro',
        icon: 'workflow',
        title: 'Sagas with compensation',
        body: 'Give a step a `compensate:` activity (in the SDKs also a wait, a timer or a child). On failure, cancel or timeout the completed steps are undone one at a time, newest first.',
      },
      {
        edition: 'pro',
        icon: 'git-branch',
        title: 'Signals, queries, children, conditions',
        body: '`wait_for` a signal, answer a `query` from state, run a `child` workflow, skip a node with `only_if`, `timer`, `parallel` and `sequence`, in Crystal and the SDKs, plus validated `update`s (named validators in Crystal, `validate:` references in the SDKs).',
      },
      {
        edition: 'pro',
        icon: 'history',
        title: 'Deterministic replay',
        body: '`replay(history, definition)` re-decides a recorded history against new code and reports the first divergence. `migrate` moves a run only if it agrees (Crystal). SDK blueprints version their changes with change gates (`change`, `gate:`).',
      },
      {
        edition: 'pro',
        icon: 'server',
        title: 'Worker build ids',
        body: 'Pin each run of a Crystal workflow worker to the build it started on (`JOOBQ_PRO_BUILD_ID`), promote a new build for new runs, and retire the old one once nothing is pinned to it.',
      },
      {
        edition: 'pro',
        icon: 'search',
        title: 'Search attributes and schedules',
        body: 'Typed attributes (keyword, int, float, bool, time) to find runs, and cron or interval workflow schedules with overlap policy, catch-up and backfill.',
      },
      {
        edition: 'pro',
        icon: 'archive',
        title: 'Scopes, continue-as-new, archive',
        body: 'Cancel a group of steps while the rest goes on (Crystal and the SDKs), roll long runs into new ones (Crystal and the SDKs), and archive closed runs, redacted by default, before retention deletes them.',
      },
    ],
  },
];
