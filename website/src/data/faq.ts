import { languageCount, sdkNames, jobsOnlyNote } from './languages';
import catalog from './catalog.generated.mjs';
import { pricingFacts } from '../lib/pricing-facts.mjs';
import { figure, benchmarkNote } from './benchmarks';

// The Pro deployment limits, from catalog/pricing.json: never typed here.
const { pro } = pricingFacts(catalog);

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
    // joobqui README, OPERATIONS.md "What lives where", licensing/client.cr heartbeat! (origin, active_users, version, instance_id, worker_count, pro_features).
    question: 'Where does my data live with the self-hosted console?',
    short: 'In your Redis and your PostgreSQL. The only traffic to us is the licence check-in, every 15 minutes: the server’s address and version, account and worker counts, the Pro features in use and an instance id.',
    answer: [
      'In your infrastructure. Jobs, workflow histories and live events stay in your Redis; accounts, API token hashes, the audit log and notification channels go to your PostgreSQL.',
      'The only traffic to us is the licence check-in, every 15 minutes: the server’s address, its version, the number of active accounts, the number of workers, which Pro features are in use and an instance id. Payload values whose keys look secret are masked in every view and export, and fields sealed with `encrypted_property` are shown as `[encrypted]`: the console holds no key to open them.',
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
    // joobqui src/services/licensing/client.cr (GRACE_WINDOW = 7.days, kept in memory, heartbeat every 15 minutes),
    // src/handlers/licensed_gate.cr, docs/site/operate/licence.md.
    question: 'What happens if the console cannot reach the license service?',
    short: 'It checks in every 15 minutes. If it cannot, the last good licence stays in force for up to 7 days; after that the console’s operations are refused until it checks in again, while the SDK gateway keeps serving, so workers keep running jobs.',
    answer: [
      'The server checks in every 15 minutes. If the license service cannot be reached, the last good license stays in force for up to 7 days after the server’s last successful check-in, as long as its paid-until date has not passed. A server that has not checked in once since it started gets no such grace.',
      'After that, or when the license is expired, unpaid or disabled, the console’s operations routes of `/api/v1` and `/metrics` answer `402 paid_license_required`; sign-in and account routes keep working, and so does the SDK gateway (`/api/v1/sdk/*`), so workers keep running jobs and workflows. JoobQ Pro needs no key, so workflows, batches and rate limits do not stop with the license; only a server or worker built on the earlier `joobq_pro` shard still depends on the Pro key the portal issues at each check-in. `./joobqui license:refresh` checks in on demand.',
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
    // src/services/licensing/ledger_connect.cr (every connected console is a deployment), catalog/pricing.json, the Terms 2.3.
    question: 'What does one licence cover?',
    short: 'One deployment: one self-hosted installation, with up to 2 server instances at once on Pro. Console accounts, workers, queues and jobs are not counted, and nothing is billed by usage.',
    answer: [
      `One deployment: one self-hosted JoobQUI installation. On Pro it may run up to 2 server instances at once (replicas, a blue/green switch); Enterprise sets no instance limit. Console accounts, workers, queues and jobs are unlimited, all ${languageCount.sdks} SDK languages are included, and nothing is billed by usage.`,
      `Every connected server counts as a deployment, a staging server included. As many additional deployments as you need are added to a Pro subscription, at the price per deployment shown on the pricing page; our team adds them on request.`,
    ],
  },
  {
    // The Terms (how Enterprise is ordered) and the Enterprise order form.
    question: 'Can you sign our contract or fill in a vendor form?',
    answer: [
      'On Pro, no: it is bought by card under the published terms, which is what keeps it at this price. Custom legal reviews, vendor forms and purchase-order invoicing are reserved for Enterprise plans.',
    ],
  },
];
