import { languageCount, sdkNames, jobsOnlyNote } from './languages';
import { figure, benchmarkNote } from './benchmarks';

// Frequently asked questions. Answers are plain text; `code` spans use backticks.
// Sources are noted per answer so they can be re-checked when behaviour changes.

export interface FaqItem {
  question: string;
  answer: string[];
  /** The answer in a sentence or two, for the home page's short list (src/data/home.ts). */
  short?: string;
}

export const faqHeading = {
  eyebrow: 'FAQ',
  title: 'Questions operators ask first',
};

export const faq: FaqItem[] = [
  {
    // joobq README (Redis URL, TLS), joobq-pro README "Single Redis", joobqui sdk_gateway.cr (claims with LMOVE: Redis 6.2),
    // joobqui src/initializers/redis/config.cr (the chain and the host name are checked).
    question: 'What Redis do I need?',
    answer: [
      'One Redis server, version 6.2 or newer (the SDK gateway claims tasks with `LMOVE`), reachable by your Crystal workers and the JoobQUI server (SDK workers never connect to it: they talk to the server over HTTPS). Connect with `REDIS_URL` as `redis://`, `rediss://` or a unix socket; ACL users are supported. Over TLS, JoobQUI checks the certificate chain and that it was issued for the host you connect to (`REDIS_CA_FILE` adds your own authority to the ones the system trusts).',
      'Redis Cluster is not supported: keys are not hash-tagged. If losing the last second of workflow history on a crash is not acceptable, run Redis with AOF `appendfsync always`. Use a `noeviction` (or `volatile-*`) policy so the console never forgets a session revocation.',
    ],
  },
  {
    // LICENSE (MIT, Copyright (c) 2025 Elias J. Perez); joobq and joobq-pro carry the same licence.
    question: 'Is it really free?',
    short: 'Yes. JoobQ, JoobQ Pro, JoobQUI and the SDKs are MIT licensed. There is no licence key, no trial, no tiers and no limit on accounts, servers or workers.',
    answer: [
      'Yes. JoobQ, JoobQ Pro, JoobQUI and every SDK are released under the MIT License: you may use, change and redistribute them, in commercial products too, as long as the copyright notice stays with the copies.',
      'There is no licence key, no trial, no tiers and nothing that counts accounts, servers, instances, workers, queues or jobs. Every feature is on for everyone, workflows, batches, rate limits, single sign-on and audit streaming included. You run the infrastructure it needs: the server, Redis and PostgreSQL.',
    ],
  },
  {
    // joobqui README, OPERATIONS.md "What lives where".
    question: 'Where does my data live with the self-hosted console?',
    short: 'In your Redis and your PostgreSQL. Nothing is sent to us.',
    answer: [
      'In your infrastructure. Jobs, workflow histories and live events stay in your Redis; accounts, API token hashes, the audit log and notification channels go to your PostgreSQL.',
      'Nothing is sent to us. Payload values whose keys look secret are masked in every view and export, and fields sealed with `encrypted_property` are shown as `[encrypted]`: the console holds no key to open them.',
    ],
  },
  {
    // joobqui sdks/<lang> (rendered from templates/sdks/ by src/services/sdk_generator.cr), src/endpoints/api/sdk_endpoints.cr,
    // templates/sdks/CONTRACT.md (long-poll delivery, engine-conducted workflows), examples/conformance/.
    question: 'Can I write workers in languages other than Crystal?',
    answer: [
      `Yes, in ${languageCount.sdks} more: ${sdkNames}. Each SDK is a small client of the SDK gateway (\`/api/v1/sdk\`) of a self-hosted JoobQUI server: it registers the worker, long-polls for tasks, renews their leases and completes or fails them with a structured stack trace. Workers never connect to Redis. Jobs and workflows both work out of the box: the server's JoobQ Pro engine conducts workflows step by step. ${jobsOnlyNote}`.trim(),
      'Crystal stays first-class: the JoobQ and JoobQ Pro shards run jobs and workflows natively, without the gateway. Python, TypeScript, Ruby, Go, Rust and PHP install from their package registries (`pip install joobq`, `npm install joobq`, `gem install joobq`, `go get github.com/azutoolkit/joobq-sdk-go`, `cargo add joobq`, `composer require azutoolkit/joobq`); Java and .NET are not on Maven Central or NuGet yet, so copy `sdks/<language>` from the joobqui repository and reference it by path. Elixir (`joobq_ex`) is new and not on Hex yet. Every language is tested against a real server by the SDK conformance suite.',
    ],
  },
  {
    // joobq docs/quick-start/azu-application.md, azu_cli commands, joobqui is an Azu app.
    question: 'How does JoobQ fit with Crystal and Azu?',
    answer: [
      'JoobQ is a plain shard: `require "joobq"`, define jobs as structs and start workers with `JoobQ.forge`. It works in any Crystal program; Crystal 1.22 or newer is required.',
      'For Azu apps, the Azu CLI generates the JoobQ setup (`azu generate joobq`) and runs workers (`azu jobs:worker`); the JoobQUI console is itself an Azu application.',
    ],
  },
  {
    // docs/site/evaluate/architecture.md: the server's only outbound calls are the ones an admin configures.
    question: 'Does the server call home?',
    short: 'No. The server contacts nothing of ours, at start or later. Its only outbound calls are the ones you configure: mail, alert webhooks, your identity provider, your SIEM.',
    answer: [
      'No. There is no licence to check and no usage to report, so the server contacts nothing of ours, at start or later. It runs the same on a network with no route to the internet.',
      'Its only outbound calls are the ones you configure: your mail server, the notification channels of your alerts (Slack, PagerDuty, webhooks), your OpenID Connect provider and, if you turn audit streaming on, your SIEM.',
    ],
  },
  {
    // docs/site/operate/scale/benchmarks.md, through src/data/benchmarks.ts (tests/benchmarks.test.mjs keeps the figures
    // equal to that page). joobq-pro's README: the old 35k jobs/s target is not established, so it is never quoted.
    question: 'How fast is it?',
    answer: [
      `In our own measurements a Crystal worker drained ${figure('crystal-drain').value} jobs per second straight from Redis, SDK workers up to ${figure('gateway-drain').value} through the gateway, and a job completed ${figure('gateway-p99').value} ms (p99) after its enqueue call. ${benchmarkNote}`,
      'Read those as orders of magnitude, not a promise: throughput depends on payload size, TLS, Redis persistence and what your jobs do. The benchmarks page in the documentation has every row and how it was measured. Measure completed jobs with your own workload.',
    ],
  },
  {
    // joobq-pro README "Guarantees and limits".
    question: 'Are jobs and activities exactly-once?',
    answer: [
      'No. JoobQ delivers at least once: after a crash or redelivery a job, or a workflow activity, can run again, so nothing here promises that a job is never duplicated. Write jobs that are safe to repeat; `ctx.dedupe_key` gives workflow activities a stable key to pass to services that support idempotency.',
      'The open-source queue does not deduplicate enqueues and has no execution timeout: `expires` only stops a job from starting after its deadline. Unique jobs and timeouts come with JoobQ Pro (and `while_locked` uniqueness with the SDK gateway). They narrow duplicates and bound waiting, they do not make a job exactly-once: a unique lock refuses a second enqueue only while it is held, and a timed-out job is failed while its fiber may still be running.',
    ],
  },
  {
    // README "Support": GitHub issues and discussions. The MIT License carries no warranty.
    question: 'Is there support?',
    short: 'Help is on GitHub: issues for bugs, discussions for questions. The software comes as the MIT License says, without warranty.',
    answer: [
      'Help is on GitHub: issues for bugs and requests, discussions for questions. The documentation covers deployment, scaling, upgrades and troubleshooting.',
      'The software is provided as is, without warranty, as the MIT License says. The source is yours to read, build and change.',
    ],
  },
];
