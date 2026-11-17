// The examples and screenshots of the Features and Languages pages. All code is read from the repository's tested
// programs by src/lib/samples.ts (the Quickstart's first workers, regions of the conformance workers); the two
// queue snippets are the ones of docs/site/develop/throttling.md. Prose here states only what
// templates/sdks/CONTRACT.md and the docs back.

import { retry } from './retry';
import type { CodeExample, CodeFile } from './code-examples';
import { languages, languageCount, sdkLanguages, jobsOnlyNote, jobsOnlySdks } from './languages';
import { SOURCES, region, regionOf, wholeFile } from '../lib/samples.mjs';

const label = (id: string): string => languages.find((language) => language.id === id)!.label;

/**
 * One tab per language whose conformance worker has every region of `names` (each region a file of the tab).
 * `only` keeps a subset, in the order given.
 */
function regionTabs(names: string[], caption: string, product: CodeExample['product'], only?: string[]): CodeExample[] {
  const sources = only ? only.map((id) => SOURCES.find((source) => source.id === id)!) : SOURCES;
  return sources
    .filter((source) => names.every((name) => regionOf(source.conformance, name) !== null))
    .map((source) => ({
      id: source.id,
      label: label(source.id),
      caption,
      product,
      files: names.map((name) => region(source.conformance, name, source.lang) as CodeFile),
    }));
}

// ---------------------------------------------------------------- Languages page

const firstWorkers: { id: string; file: CodeFile }[] = SOURCES.filter((source) => source.quickstart).map((source) => ({
  id: source.id,
  file: wholeFile(source.quickstart!, source.lang) as CodeFile,
}));
const lineCounts = firstWorkers.map(({ file }) => file.code.split('\n').length);

export const firstWorker = {
  eyebrow: 'Your first worker',
  title: 'A complete worker, not an excerpt',
  intro: `Each tab is a whole program, ${Math.min(...lineCounts)} to ${Math.max(...lineCounts)} lines: the Quickstart’s first worker, which the SDK test suite builds and starts against a real server in every one of these languages.`,
  steps: [
    { title: 'Define a job', body: 'A function or a small class, with a name and a queue. The payload is plain JSON.' },
    { title: 'Connect', body: 'The server’s address and its SDK token, from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`. No Redis credentials.' },
    { title: 'Start', body: 'The worker registers itself and long-polls for work. It shows up on the console’s Workers page.' },
  ],
  // docs/site/quickstart.md, step 9.
  enqueue: {
    title: 'Then give it something to do',
    code: `curl -sS -X POST "$JOOBQ_GATEWAY_URL/api/v1/sdk/jobs" \\
  -H "Authorization: Bearer $JOOBQ_SDK_TOKEN" \\
  -H "Content-Type: application/json" \\
  -d '{"queue":"default","job_type":"welcome.email","payload":{"to":"ada@example.com"}}'`,
    output: 'Welcome email sent to ada@example.com',
  },
  examples: firstWorkers.map(({ id, file }): CodeExample => ({
    id,
    label: label(id),
    caption: 'Handles the job type `welcome.email` on the queue `default`, prints a line and returns the address.',
    badge: `${file.code.split('\n').length} lines`,
    files: [file],
  })),
  note: `Crystal has no tab here: a Crystal application runs its jobs on the JoobQ shards, straight from Redis.${jobsOnlySdks ? ` ${jobsOnlySdks} is new and not part of that suite yet.` : ''}`,
};

export const crossLanguage = {
  eyebrow: 'Mix and match',
  title: 'Enqueue in one language, run it in another',
  intro:
    'A job is a name, a queue and a JSON payload. Any SDK, or a plain HTTP request, can enqueue it, and whichever service registered that name runs it. The gateway holds the one implementation of retries, delays, leases and dead letters, so the rules do not change with the language.',
  flow: [
    { kicker: 'Enqueue', title: 'Your API, in any language', detail: 'client.enqueue · ctx.enqueue · POST /api/v1/sdk/jobs' },
    { kicker: 'Gateway', title: 'One set of rules', detail: 'retries · delays · leases · dead letters' },
    { kicker: 'Run', title: 'The service that owns the job', detail: 'a worker in any of the SDK languages' },
  ],
  examples: regionTabs(['job-delay'], 'A handler enqueues a second job through its context, to run 1.5 seconds later. From the conformance workers.', 'console'),
};

export const workflowDsl = {
  eyebrow: 'One DSL · JoobQ Pro',
  title: 'The same workflow, spelled in your language',
  intro: `A saga in each language: reserve, then charge, and release the reservation if a later step fails. Crystal runs it on the engine directly; an SDK declares it and the server’s engine conducts it, sending each step to a worker as its own task. Workflows need a JoobQ Pro key on the server. ${jobsOnlyNote}`.trim(),
  examples: regionTabs(['wf-saga'], 'A two-step saga with a compensation for the first step. From the conformance workers.', 'pro'),
};

export const teamNotes = {
  eyebrow: 'Built for teams',
  title: 'Small, predictable, pleasant to work with',
  items: [
    { title: 'Runs inside your app', body: 'A worker boots your application the way a web request does and uses its configuration, database pools and clients. No SDK carries an application object of its own.' },
    { title: 'Request context travels', body: 'What the producer attached (`tenant_id`, `request_id`, `traceparent`) arrives in the handler as `ctx.context`, and carries on to the jobs that handler enqueues.' },
    { title: 'Middleware you already know', body: '`worker.use(mw)` wraps every task: time it, log it, change its output or skip it. The first one registered is the outermost.' },
    { title: 'Nothing to expose', body: 'Workers long-poll over HTTPS and are woken the moment a job lands. No inbound port, and no Redis credentials outside the server.' },
    { title: 'Errors you can read', body: 'A failed job reports its error class, message and stack frames as its own language prints them, and the console’s dead-letter view shows them that way.' },
    { title: 'Tested as a set', body: `One conformance suite runs ${SOURCES.length} languages against a real server: retries, delays, sealed fields, middleware and workflows.` },
  ],
};

// ---------------------------------------------------------------- Features page

/** A console screenshot of docs/site/public/screenshots (made in mock mode by docs/scripts/screenshots.mjs). */
export interface ShotRef {
  /** File name without the theme and extension: `<name>-dark.webp`, `<name>-light.webp`. */
  name: string;
  alt: string;
  caption: string;
}

export interface FeatureRow {
  eyebrow: string;
  tone: 'accent' | 'pro';
  title: string;
  body: string;
  /** Unique on the page: prefixes the tab ids. */
  id: string;
  examples: CodeExample[];
  /** Shown under the tabs: why a language has no tab, or what the tabs of a mixed row are. */
  without?: string;
  shot: ShotRef;
}

export const featureShowcase = {
  eyebrow: 'See it work',
  title: 'The code you write, and what you see when it runs',
  intro: `Samples are cut from the conformance workers, which run against a real server in ${SOURCES.length} languages. Screenshots are the JoobQUI console with sample data.`,
  /** The samples are test programs: say what their harness call is (tests/showcase-copy.test.mjs). */
  note: 'A `report` call in a sample (`Report` in .NET) is the test suite recording what the handler received. Your handler does its own work there.',
  rows: [
    {
      id: 'ex-typed',
      eyebrow: 'Typed jobs',
      tone: 'accent',
      title: 'A job is a struct the compiler checks',
      body: 'Properties are typed and arguments travel as JSON. A field marked `encrypted_property` (`encrypted_fields` in the SDKs) is sealed with AES-256-GCM before it is stored, and the console shows it as `[encrypted]`.',
      examples: regionTabs(['job-sealed'], 'A job with a sealed field.', 'oss'),
      shot: { name: 'jobs', alt: 'The console’s Jobs page: a table of jobs with their queue, state, attempts and arguments.', caption: 'Jobs page: what is waiting, delayed, retrying or running.' },
    },
    {
      id: 'ex-retry',
      eyebrow: 'Retries and dead letters',
      tone: 'accent',
      title: 'Fail, back off, try again; then park it',
      body: `A transient error is retried with ${retry.noun}. A non-retryable error, or the last attempt, moves the job to the dead-letter set with its error, where it can be inspected and redriven. Delivery is at least once, so write jobs that are safe to repeat.`,
      examples: regionTabs(['job-retry'], 'One job fails twice and then succeeds; another raises a non-retryable error and is dead-lettered.', 'oss'),
      shot: { name: 'dead-letters', alt: 'The console’s Dead letters page: failed jobs with their error class, message and stack trace, and Retry and Delete actions.', caption: 'Dead letters page: the error, its stack trace, retry or delete.' },
    },
    {
      id: 'ex-later',
      eyebrow: 'Delays and schedules',
      tone: 'accent',
      title: 'Run it later, or on a schedule',
      body: '`delay(for:)` in Crystal and a delay option in the SDKs run a job later; cron and interval schedules are declared in code and can be paused, resumed or run now from the console.',
      examples: regionTabs(['job-delay'], 'A job enqueued to run 1.5 seconds later.', 'oss'),
      shot: { name: 'schedules', alt: 'The console’s Schedules page: recurring jobs with their cron expression, next run and Pause and Run now actions.', caption: 'Schedules page: next run, pause, resume, run now.' },
    },
    {
      id: 'ex-queues',
      eyebrow: 'Queues',
      tone: 'accent',
      title: 'Throttle, pause and resize a queue',
      body: 'A queue has a worker count and, if you want one, a throttle of so many jobs per period, applied when a worker claims a job. From the console an operator pauses, resumes, clears or resizes a queue while it runs.',
      // docs/site/develop/throttling.md.
      examples: [
        {
          id: 'crystal',
          label: 'Crystal',
          caption: 'The fourth argument of the queue macro is the throttle.',
          product: 'oss',
          files: [{ filename: 'config', lang: 'crystal', code: `JoobQ.configure do\n  queue "my_queue", 10, MyJob, {limit: 100, period: 1.minute}\nend` }],
        },
        ...regionTabs(['rate-limit'], 'From a handler: a named rate limit of two calls a minute, asked three times (JoobQ Pro).', 'pro'),
        {
          id: 'api',
          label: 'Console API',
          caption: 'A queue that only SDK workers serve gets its throttle from the Queues page or the API (operator role).',
          product: 'console',
          files: [
            {
              filename: 'terminal',
              lang: 'bash',
              code: `curl -X PUT "$JOOBQUI_URL/api/v1/queues/emails/throttle" -H "Authorization: Bearer $TOKEN" \\\n  -H "Content-Type: application/json" -d '{"limit": 10, "period_ms": 60000}'`,
            },
          ],
        },
      ],
      without: 'A queue throttle is set on the queue, in Crystal or from the console. The SDK tabs show the other limit, a named rate limit a handler asks for (JoobQ Pro); Crystal calls `JoobQPro::RateLimiter` for it.',
      shot: { name: 'queues', alt: 'The console’s Queues page: one card per queue with its waiting, running and dead counts, a concurrency slider, and Pause and Clear buttons.', caption: 'Queues page: pause, resume, clear and concurrency per queue.' },
    },
    {
      id: 'ex-pro',
      eyebrow: 'Batches and metrics · JoobQ Pro',
      tone: 'pro',
      title: 'Fan out a batch, watch the latency',
      body: 'JoobQ Pro adds batches whose callbacks run as ordinary jobs when the members finish, latency percentiles and alert rules. The overview charts throughput and p50, p95 and p99 live.',
      examples: regionTabs(['batch'], 'A batch of three jobs with completion callbacks, and the callback reading the batch’s result.', 'pro'),
      without: 'Crystal has no tab: it runs Pro batches on the shard, with `JoobQPro::Batch`, not through the gateway.',
      shot: { name: 'overview', alt: 'The console’s Overview page: throughput and latency charts, queue backlog and busy workers.', caption: 'Overview page: throughput, latency percentiles, backlog.' },
    },
  ] satisfies FeatureRow[],
};

export { languageCount, sdkLanguages };
