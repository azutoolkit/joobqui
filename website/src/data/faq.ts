import { languageCount, sdkNames, jobsOnlyNote } from './languages';
import { figure, benchmarkNote } from './benchmarks';
import { site } from './site.config';

// The address a team writes to for paid support (site.config.ts `contactUrl`), as text.
const contactAddress = site.contactUrl.replace(/^mailto:/, '');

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
    // joobq README (Redis URL, TLS), joobq's docs/reference/compatibility.md (one Redis, not Redis Cluster), joobqui sdk_gateway.cr (claims with LMOVE: Redis 6.2),
    // joobqui src/initializers/redis/config.cr (the chain and the host name are checked).
    question: 'What Redis do I need?',
    answer: [
      'One Redis server, version 6.2 or newer (the SDK gateway claims tasks with `LMOVE`), reachable by your Crystal workers and the JoobQUI server (SDK workers never connect to it: they talk to the server over HTTPS). Connect with `REDIS_URL` as `redis://`, `rediss://` or a unix socket; ACL users are supported. Over TLS, JoobQUI checks the certificate chain and that it was issued for the host you connect to (`REDIS_CA_FILE` adds your own authority to the ones the system trusts).',
      'Redis Cluster is not supported: keys are not hash-tagged. If losing the last second of workflow history on a crash is not acceptable, run Redis with AOF `appendfsync always`. Use a `noeviction` (or `volatile-*`) policy so the console never forgets a session revocation.',
    ],
  },
  {
    // joobqui README, OPERATIONS.md "What lives where". The server has no licence client: it makes no call to JoobQ.
    question: 'Where does my data live with the self-hosted console?',
    short: 'In your Redis and your PostgreSQL. The server makes no call to JoobQ, so nothing about your jobs, accounts or workers reaches us.',
    answer: [
      'In your infrastructure. Jobs, workflow histories and live events stay in your Redis; accounts, API token hashes, the audit log and notification channels go to your PostgreSQL.',
      'The server makes no call to JoobQ, so nothing about your jobs, accounts or workers reaches us. Payload values whose keys look secret are masked in every view and export, and fields sealed with `encrypted_property` are shown as `[encrypted]`: the console holds no key to open them.',
    ],
  },
  {
    // joobqui sdks/<lang> (rendered from templates/sdks/ by src/services/sdk_generator.cr), src/endpoints/api/sdk_endpoints.cr,
    // templates/sdks/CONTRACT.md (long-poll delivery, engine-conducted workflows), examples/conformance/.
    question: 'Can I write workers in languages other than Crystal?',
    answer: [
      `Yes, in ${languageCount.sdks} more: ${sdkNames}. Each SDK is a small client of the SDK gateway (\`/api/v1/sdk\`) of a self-hosted JoobQUI server: it registers the worker, long-polls for tasks, renews their leases and completes or fails them with a structured stack trace. Workers never connect to Redis. The server’s engine conducts workflows step by step, with no extra key. ${jobsOnlyNote}`.trim(),
      'Crystal stays first-class: the `joobq` shard, JoobQ Pro included, runs jobs and workflows natively, without the gateway. Python, TypeScript, Ruby, Go, Rust and PHP install from their package registries (`pip install joobq`, `npm install joobq`, `gem install joobq`, `go get github.com/azutoolkit/joobq-sdk-go`, `cargo add joobq`, `composer require azutoolkit/joobq`); Java and .NET are not on Maven Central or NuGet yet, so copy `sdks/<language>` from the joobqui repository and reference it by path. Elixir (`joobq_ex`) is new and not on Hex yet. Every language is tested against a real server by the SDK conformance suite.',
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
    // The server has no licence client and no licence gate (src/handlers/sdk_gate.cr authenticates SDKs only). What it
    // calls is what an admin configures: docs/site/operate/access.md (OIDC), operate/audit-streaming.md (SIEM), and the
    // notification channels of the comparison table.
    question: 'Does the server need to reach JoobQ?',
    short: 'No. It needs no licence key and makes no call to JoobQ. It talks to your Redis and your PostgreSQL, and to what you configure: your identity provider, your alert channels, your SIEM.',
    answer: [
      'No. The server needs no licence key and makes no call to JoobQ, and nothing in it expires.',
      'It talks to your Redis and your PostgreSQL, and to the services you configure: your OpenID Connect provider for single sign-on, your alert channels (email, Slack, PagerDuty, webhooks) and your SIEM for audit log streaming.',
    ],
  },
  {
    // docs/site/operate/scale/benchmarks.md, through src/data/benchmarks.ts (tests/benchmarks.test.mjs keeps the figures
    // equal to that page). joobq's README: the historical 35,000 jobs/second claim is not established, so it is never quoted.
    question: 'How fast is it?',
    answer: [
      `In our own measurements a Crystal worker drained ${figure('crystal-drain').value} jobs per second straight from Redis, SDK workers up to ${figure('gateway-drain').value} through the gateway, and a job completed ${figure('gateway-p99').value} ms (p99) after its enqueue call. ${benchmarkNote}`,
      'Read those as orders of magnitude, not a promise: throughput depends on payload size, TLS, Redis persistence and what your jobs do. The benchmarks page in the documentation has every row and how it was measured. Measure completed jobs with your own workload.',
    ],
  },
  {
    // joobq's docs/reference/delivery-guarantees.md and docs/explanation/pro-features.md.
    question: 'Are jobs and activities exactly-once?',
    answer: [
      'No. JoobQ delivers at least once: after a crash or redelivery a job, or a workflow activity, can run again, so nothing here promises that a job is never duplicated. Write jobs that are safe to repeat; `ctx.dedupe_key` gives workflow activities a stable key to pass to services that support idempotency.',
      'Without JoobQ Pro, the queue does not deduplicate enqueues and has no execution timeout: `expires` only stops a job from starting after its deadline. Unique jobs and timeouts come with JoobQ Pro, in the same shard (and `while_locked` uniqueness with the SDK gateway). They narrow duplicates and bound waiting, they do not make a job exactly-once: a unique lock refuses a second enqueue only while it is held, and a timed-out job is failed while its fiber may still be running.',
    ],
  },
  {
    // The LICENSE of the joobq and joobqui repositories and of each SDK (MIT); docs/site/operate/access.md and
    // operate/audit-streaming.md (single sign-on and audit streaming are part of every server).
    question: 'Is anything limited or paid?',
    short: `No. JoobQ, JoobQ Pro, the SDKs and the JoobQUI server are MIT licensed and free to run. Accounts, deployments, server instances, workers, queues and jobs are not counted, and single sign-on and audit log streaming are included.`,
    answer: [
      `No. JoobQ, JoobQ Pro, the ${languageCount.sdks} worker SDKs and the self-hosted JoobQUI server are MIT licensed and free to run. Console accounts, deployments, server instances, workers, queues and jobs are not counted, and nothing is billed by usage.`,
      'Single sign-on (OpenID Connect) and audit log streaming to a SIEM are part of every server. What you pay for is your own infrastructure: the server, Redis and PostgreSQL.',
    ],
  },
  {
    // The owner's decision: paid support by contact, with no published price. site.config.ts `contactUrl`.
    question: 'Can we pay for support?',
    short: `Yes, by arrangement. Write to ${contactAddress} and say what you run and what you need.`,
    answer: [
      `Yes, by arrangement. Write to ${contactAddress} and say what you run and what you need: paid support, or help with a deployment in a larger organization. There is no price list and nothing to buy on this site.`,
      'Without it, the software is the same: every feature is in the MIT releases.',
    ],
  },
];
