// Code shown in the hero's tabs. Every sample is copied from code that is run, never written for the page:
// - job and workflow: regions of the conformance workers (examples/conformance/<lang>/, the `# region NAME` markers
//   that docs/snippets.yml also uses), which script/sdk-conformance builds and runs against a real server;
// - console: the commands of the docs site's Quickstart (docs/site/quickstart.md, deploy/selfhosted.compose.yml).
// When a worker or the Quickstart changes, copy the region again (dedented, unchanged otherwise) and run `pnpm build`.

export type CodeLang =
  | 'crystal'
  | 'yaml'
  | 'bash'
  | 'dockerfile'
  | 'json'
  | 'text'
  | 'python'
  | 'typescript'
  | 'ruby'
  | 'go'
  | 'toml'
  | 'java'
  | 'php'
  | 'csharp';

export interface CodeFile {
  filename: string;
  lang: CodeLang;
  code: string;
}

export interface CodeExample {
  id: string;
  label: string;
  /** One sentence under the tab, saying what the sample does. */
  caption: string;
  /** Edition pill in the tab header. Leave it out and set `badge` for samples that are not about one edition. */
  product?: 'oss' | 'pro' | 'console';
  /** Plain label shown instead of the edition pill. */
  badge?: string;
  /** The hero workbench's status bar: what the sample shows, only claims the code on screen backs. */
  status?: string[];
  files: CodeFile[];
}

export const heroExamples: CodeExample[] = [
  {
    id: 'job',
    label: 'Define a Job',
    caption: 'A typed Crystal job with an AES-256-GCM sealed field, and a delayed enqueue of it. MIT licensed; tested against a real server.',
    product: 'oss',
    status: ['AES-256-GCM sealed field', 'retries: 3', 'delayed enqueue 1.5 s'],
    files: [
      {
        filename: 'worker.cr',
        lang: 'crystal',
        code: `# worker.cr (excerpt): a job with a sealed field
struct SealedJob
  include JoobQ::Job

  @queue = SEALED
  @retries = 3
  @max_retries = 3
  @expires = 1.day.from_now.to_unix_ms

  property probe : String = ""
  property enqueued_before_ms : Int64 = 0_i64
  encrypted_property card_number : String = "", job_name: "Conf::SealedJob"

  def initialize
  end

  def initialize(@probe : String, @card_number : String, @enqueued_before_ms : Int64 = 0_i64)
  end

  def perform
    Conf.report("sealed", probe, {"card_sha256" => Conf.any(Digest::SHA256.hexdigest(card_number)), "enqueued_before_ms" => Conf.any(enqueued_before_ms)})
  end
end

# ...and, in another job's perform, a delayed enqueue of it
when "conf.produce"
  before = Conf.now_ms # before the call: the delay counts from when the job is stored
  jid = SealedJob.delay(for: 1.5.seconds, probe: probe, card_number: card_number, enqueued_before_ms: before)
  Conf.report("produce", probe, {"jid" => Conf.any(jid.to_s)})`,
      },
    ],
  },
  {
    id: 'sdk',
    label: 'Jobs in 8 More Languages',
    caption: 'The same kind of jobs in Python, through the SDK gateway of a self-hosted JoobQUI: retries, a non-retryable failure and a delayed enqueue.',
    product: 'console',
    status: ['SDK gateway', 'retry until attempt 3', 'NonRetryableError → dead letter', 'delay_ms=1500'],
    files: [
      {
        filename: 'worker.py',
        lang: 'python',
        code: `# worker.py (excerpt): jobs through the SDK gateway
@job("conf.retry", queue=QUEUE, retries=3)
def retry_job(payload, ctx):
    if ctx.attempt < 3:
        raise RuntimeError(f"transient failure on attempt {ctx.attempt}")
    report(ctx, "retry", payload, attempt=ctx.attempt)


@job("conf.dead", queue=QUEUE)
def dead_job(payload, ctx):
    report(ctx, "dead_attempt", payload)
    raise NonRetryableError(f"permanent failure {payload['probe']}")

@job("conf.produce", queue=QUEUE)
def produce_job(payload, ctx):
    before = now_ms()  # before the call: the gateway counts the delay from when it receives it
    res = ctx.enqueue(sealed_job, {"probe": payload["probe"], "card_number": payload["card_number"], "enqueued_before_ms": before},
                      delay_ms=1500)
    report(ctx, "produce", payload, jid=res["jid"])`,
      },
    ],
  },
  {
    id: 'workflow',
    label: 'Durable Workflow & Saga',
    caption:
      'A saga whose failed charge releases the reservation, and a run that waits for an approve signal: in Crystal on the engine, and in Python as a blueprint the engine conducts.',
    product: 'pro',
    status: ['event-sourced saga', 'compensate: release', 'wait_for signal "approve" · 60 s timeout'],
    files: [
      {
        filename: 'worker.cr',
        lang: 'crystal',
        code: `# worker.cr (excerpt): two workflows
workflow "conf-saga-#{LANG}" do
  step "reserve", Reserve, input: {probe: input(:probe)}, compensate: compensation(Release, input: ref("steps.reserve.output.reservation"))
  step "charge", Charge
end,

workflow "conf-signal-#{LANG}" do
  step "before", Ok
  wait_for "approval", signal: "approve", timeout: 60.seconds
  step "after", Approved, input: {by: ref("steps.approval.output.by")}
end,`,
      },
      {
        filename: 'worker.py',
        lang: 'python',
        code: `# worker.py (excerpt): the same workflows as blueprints
wf("saga").step("reserve", reserve, input={"probe": input("probe")},
                compensate=compensation(release, input=output("reserve", "reservation")))
          .step("charge", charge),

wf("signal").step("before", before).wait_for("approval", signal="approve", timeout_ms=60000)
            .step("after", approved, input={"by": output("approval", "by")}),`,
      },
    ],
  },
  {
    id: 'console',
    label: 'Run Self-Hosted Console',
    caption:
      'The Quickstart: Docker Compose runs the licensed server beside PostgreSQL, Redis and Caddy. There is no licence key: you open the server, enter the setup code from its log and Sign in with JoobQ, then create the first admin.',
    product: 'console',
    status: ['self-hosted', 'Docker Compose', 'settings and licence in /data', 'Sign in with JoobQ'],
    files: [
      {
        filename: 'deploy/.env',
        lang: 'text',
        code: `JOOBQUI_SELF_HOSTED_IMAGE=ghcr.io/azutoolkit/joobqui-selfhosted:<your release tag>
JOOBQUI_SELF_HOSTED_DOMAIN=queues.example.com`,
      },
      {
        filename: 'terminal',
        lang: 'bash',
        code: `# From the Quickstart: run it from the folder that holds deploy/, after writing secrets/ and deploy/.env
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis run --rm migrate
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env --profile redis --profile https up -d

# Until it has a licence the server serves its setup page: open it, enter this code, Sign in with JoobQ
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env logs app | grep -A4 "not set up yet"
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui doctor

# Sign-up is closed by default: the first account made on the command line is an admin
docker compose -f deploy/selfhosted.compose.yml --env-file deploy/.env exec app ./joobqui accounts:create admin@example.com admin

# Just trying it? One container, nothing configured: the setup page asks for everything
docker run -d -p 4000:4000 -v joobqui-data:/data ghcr.io/azutoolkit/joobqui-selfhosted:latest`,
      },
    ],
  },
];
