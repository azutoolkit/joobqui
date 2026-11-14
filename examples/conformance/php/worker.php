<?php
// PHP conformance worker (script/sdk-conformance, templates/sdks/CONTRACT.md).
declare(strict_types=1);

// #region sdk-install
require_once __DIR__ . '/../../../sdks/php/src/JoobQClient.php';
// #endregion sdk-install

use JoobQ\DSL;
use JoobQ\ExecutionContext;
use JoobQ\Job;
use JoobQ\JoobQClient;
use JoobQ\JoobQWorker;
use JoobQ\NonRetryableException;

define('LANG', getenv('CONF_LANG'));
define('QUEUE', getenv('CONF_QUEUE'));
define('WF_QUEUE', getenv('CONF_WF_QUEUE'));
define('RESULTS', getenv('CONF_RESULTS_QUEUE'));
define('WORKER_ID', (string)getenv('CONF_WORKER_ID'));

/** worker_middleware: task id -> what ran, in order. Static state, as an application keeps its own. */
final class Traces
{
    /** @var array<string, list<string>> */
    public static array $all = [];

    /** The pid of the pool process that ran onProcessStart (null in the parent, which never calls it). */
    public static ?int $startedIn = null;

    /** Appends a mark to a task's trace (one PHP process runs a task's whole chain, so no lock is needed). */
    public static function add(string $taskId, string $mark): array
    {
        self::$all[$taskId][] = $mark;
        return self::$all[$taskId];
    }

    /** onProcessStart: a pool process starts with no traces of its own and records that it ran the hook. */
    public static function started(): void
    {
        self::$all = [];
        self::$startedIn = getmypid();
    }
}

function now_ms(): int
{
    return (int)floor(microtime(true) * 1000);
}

function report(ExecutionContext $ctx, string $scenario, array $p, array $values = []): array
{
    return $ctx->enqueueJob(RESULTS, 'conf.result', ['scenario' => $scenario, 'probe' => $p['probe'] ?? null, 'now_ms' => now_ms()] + $values);
}

/** Sleeps for the whole time even when a signal interrupts usleep. */
function sleep_ms(int $ms): void
{
    $until = microtime(true) + $ms / 1000;
    while (($left = $until - microtime(true)) > 0) {
        usleep((int)($left * 1_000_000));
    }
}

abstract class ConfJob extends Job
{
    public static string $queue = QUEUE;
}

// #region job-define
final class ContextJob extends ConfJob
{
    public static function jobName(): string { return 'conf.context'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        return report($ctx, 'context', $p, ['tenant' => $ctx->context['tenant_id'] ?? null, 'x' => $p['x'] ?? null]);
    }
}
// #endregion job-define

// #region job-retry
final class RetryJob extends ConfJob
{
    public static int $retries = 3;
    public static function jobName(): string { return 'conf.retry'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $attempt = (int)$ctx->task['attempt'];
        if ($attempt < 3) {
            throw new RuntimeException("transient failure on attempt {$attempt}");
        }
        return report($ctx, 'retry', $p, ['attempt' => $attempt]);
    }
}

final class DeadJob extends ConfJob
{
    public static function jobName(): string { return 'conf.dead'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        report($ctx, 'dead_attempt', $p);
        throw new NonRetryableException("permanent failure {$p['probe']}");
    }
}
// #endregion job-retry

final class ExhaustJob extends ConfJob
{
    public static int $retries = 1;
    public static function jobName(): string { return 'conf.exhaust'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        throw new RuntimeException("always failing {$p['probe']}");
    }
}

// #region job-sealed
final class SealedJob extends ConfJob
{
    public static array $encryptedFields = ['card_number'];
    public static function jobName(): string { return 'conf.sealed'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        return report($ctx, 'sealed', $p, ['card_sha256' => hash('sha256', $p['card_number']), 'enqueued_before_ms' => $p['enqueued_before_ms'] ?? null]);
    }
}
// #endregion job-sealed

// #region job-delay
final class ProduceJob extends ConfJob
{
    public static function jobName(): string { return 'conf.produce'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $before = now_ms(); // before the call: the gateway counts the delay from when it receives it
        $res = $ctx->enqueue(SealedJob::class, ['probe' => $p['probe'], 'card_number' => $p['card_number'], 'enqueued_before_ms' => $before], ['delay_ms' => 1500]);
        return report($ctx, 'produce', $p, ['jid' => $res['jid']]);
    }
}
// #endregion job-delay

final class RunAtJob extends ConfJob
{
    public static function jobName(): string { return 'conf.runat'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        return report($ctx, 'runat', $p, ['enqueued_before_ms' => $p['enqueued_before_ms'] ?? null]);
    }
}

// #region job-run-at
final class ProduceRunAtJob extends ConfJob
{
    public static function jobName(): string { return 'conf.produce_runat'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $before = now_ms(); // absolute schedule: the gateway honours run_at_ms as a wall-clock instant
        $res = $ctx->enqueue(RunAtJob::class, ['probe' => $p['probe'], 'enqueued_before_ms' => $before], ['run_at_ms' => $before + 1500]);
        return report($ctx, 'produce_runat', $p, ['jid' => $res['jid']]);
    }
}
// #endregion job-run-at

final class OptJob extends ConfJob
{
    public static function jobName(): string { return 'conf.opt'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        return report($ctx, 'opt', $p, ['tag' => $p['tag'] ?? null]);
    }
}

// #region job-options
final class ProduceOptionsJob extends ConfJob
{
    public static function jobName(): string { return 'conf.produce_options'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $key = 'optkey-' . $p['probe'];
        $ctx->enqueue(OptJob::class, ['probe' => $p['probe'], 'tag' => 'first'], ['expires_ms' => 3600000, 'timeout_ms' => 60000, 'unique_key' => $key, 'unique_ttl_ms' => 60000]);
        $ctx->enqueue(OptJob::class, ['probe' => $p['probe'], 'tag' => 'second'], ['unique_key' => $key, 'unique_ttl_ms' => 60000]); // same key -> deduplicated
        return report($ctx, 'produce_options', $p);
    }
}
// #endregion job-options

final class SchedJob extends ConfJob
{
    public static function jobName(): string { return 'conf.sched'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        return report($ctx, 'sched', $p);
    }
}

// #region schedule
final class RegisterSchedJob extends ConfJob
{
    public static function jobName(): string { return 'conf.register_sched'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $probe = $p['probe'];
        $res = $ctx->client->registerSchedule('conf-sched-' . LANG . '-' . $probe, 'conf.sched', QUEUE, ['every' => '3 seconds', 'payload' => ['probe' => $probe]]);
        return report($ctx, 'register_sched', $p, ['id' => $res['id'] ?? null]);
    }
}
// #endregion schedule

// #region rate-limit
final class RateLimitJob extends ConfJob
{
    public static function jobName(): string { return 'conf.ratelimit'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $key = 'rl-' . $p['probe'];
        $r1 = $ctx->client->rateLimit($key, 2, 60000);
        $r2 = $ctx->client->rateLimit($key, 2, 60000);
        $r3 = $ctx->client->rateLimit($key, 2, 60000);
        return report($ctx, 'ratelimit', $p, [
            'allowed1' => $r1['allowed'] ?? null,
            'allowed2' => $r2['allowed'] ?? null,
            'allowed3' => $r3['allowed'] ?? null,
            'retry3' => $r3['retry_after_ms'] ?? null,
        ]);
    }
}
// #endregion rate-limit

final class BatchMemberJob extends ConfJob
{
    public static function jobName(): string { return 'conf.batchmember'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        if (!empty($p['fail'])) {
            throw new \RuntimeException('batch member failed on purpose');
        }
        return ['n' => $p['n'] ?? null];
    }
}

// #region batch
final class ProduceBatchJob extends ConfJob
{
    public static function jobName(): string { return 'conf.produce_batch'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $members = [];
        foreach ([1, 2, 3] as $n) {
            $members[] = ['queue' => QUEUE, 'job_type' => 'conf.batchmember',
                'payload' => ['probe' => $p['probe'], 'n' => $n, 'fail' => $n === 3], 'max_retries' => 0];
        }
        $done = ['queue' => QUEUE, 'job_type' => 'conf.batchdone', 'payload' => ['probe' => $p['probe']]];
        $res = $ctx->createBatch($members, ['on_complete' => $done, 'on_failure' => $done, 'description' => 'conformance ' . $p['probe']]);
        return report($ctx, 'produce_batch', $p, ['batch_id' => $res['batch_id'] ?? null, 'total' => $res['total'] ?? null]);
    }
}

final class BatchDoneJob extends ConfJob
{
    public static function jobName(): string { return 'conf.batchdone'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $batch = $p['batch']; // [id, kind, total, succeeded, failed]
        $status = $ctx->getBatch($batch['id'])['status'] ?? null;
        return report($ctx, 'batchdone', $p, ['kind' => $batch['kind'], 'total' => $batch['total'],
            'succeeded' => $batch['succeeded'], 'failed' => $batch['failed'], 'status' => $status]);
    }
}
// #endregion batch

// #region client-reads
final class WfClientJob extends ConfJob
{
    public static function jobName(): string { return 'conf.wfclient'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $wf = $p['wf_id'];
        $doubled = $ctx->queryWorkflow($wf, 'doubled');
        $run = $ctx->describeWorkflow($wf);
        $events = $ctx->workflowHistory($wf);
        $changed = $ctx->upsertWorkflowAttributes($wf, set: ['conf_tag' => $p['probe']]);
        $ctx->signalWorkflow($wf, 'release', ['by' => $p['probe']]);
        $result = $ctx->workflowResult($wf, waitMs: 20000);
        return report($ctx, 'wfclient', $p, [
            'doubled' => $doubled,
            'status' => $run['status'] ?? null,
            'closed' => $run['closed'] ?? null,
            'events' => count($events),
            'tag' => $changed['attributes']['conf_tag'] ?? null,
            'result_status' => $result['status'] ?? null,
            'result_closed' => $result['closed'] ?? null,
        ]);
    }
}
// #endregion client-reads

// #region wf-update-client
final class WfUpdateJob extends ConfJob
{
    public static function jobName(): string { return 'conf.wfupdate'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $outcome = $ctx->updateWorkflow($p['wf_id'], 'echo', ['v' => $p['probe']], waitMs: 10000);
        return report($ctx, 'wfupdate', $p, ['status' => $outcome['status'] ?? null, 'got' => $outcome['result']['got'] ?? null]);
    }
}
// #endregion wf-update-client

final class UniqueSlowJob extends ConfJob
{
    public static function jobName(): string { return 'conf.uniqueslow'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        sleep(2);
        return report($ctx, 'uniqueslow', $p, ['n' => $p['n'] ?? null]);
    }
}

// #region job-unique-mode
final class ProduceUniqueJob extends ConfJob
{
    public static function jobName(): string { return 'conf.produce_unique'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $key = 'um-' . $p['probe'];
        $ctx->client->enqueueJob(QUEUE, 'conf.uniqueslow', ['probe' => $p['probe'], 'n' => 1], ['unique_key' => $key, 'unique_mode' => 'until_executed']);
        $ctx->client->enqueueJob(QUEUE, 'conf.uniqueslow', ['probe' => $p['probe'], 'n' => 2], ['unique_key' => $key, 'unique_mode' => 'until_executed']);
        return report($ctx, 'produce_unique', $p);
    }
}
// #endregion job-unique-mode

final class ReenqueueUniqueJob extends ConfJob
{
    public static function jobName(): string { return 'conf.reenqueue_unique'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        $key = 'um-' . $p['probe'];
        $ctx->client->enqueueJob(QUEUE, 'conf.uniqueslow', ['probe' => $p['probe'], 'n' => 3], ['unique_key' => $key, 'unique_mode' => 'until_executed']);
        return report($ctx, 'reenqueue_unique', $p);
    }
}

final class SlowJob extends ConfJob
{
    public static function jobName(): string { return 'conf.slow'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        sleep_ms((int)($p['ms'] ?? 2500));
        return report($ctx, 'slow', $p);
    }
}

final class MwJob extends ConfJob
{
    public static function jobName(): string { return 'conf.mw'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        Traces::add((string)$ctx->task['id'], 'handler');
        // onProcessStart ran in the process that runs this task (a pool forks with ext-pcntl and ext-posix).
        $pooled = function_exists('pcntl_fork') && function_exists('posix_kill');
        report($ctx, 'process_start', $p, ['pooled' => $pooled, 'process_started' => Traces::$startedIn === getmypid()]);
        return ['x' => 1];
    }
}

final class MwSkipJob extends ConfJob
{
    public static function jobName(): string { return 'conf.mw_skip'; }
    public static function perform(array $p, ExecutionContext $ctx): mixed
    {
        report($ctx, 'mw_skip_ran', $p); // must never run: m2 does not call next
        return ['ran' => true];
    }
}

const MW_TASKS = ['conf.mw', 'conf.mw_skip'];

// #region middleware
/** Outer middleware: runs first, reports what ran inside it and the output it got back. */
function m1(ExecutionContext $ctx, callable $next): mixed
{
    if (!in_array($ctx->task['name'] ?? '', MW_TASKS, true)) {
        return $next();
    }
    $id = (string)$ctx->task['id'];
    Traces::add($id, 'm1');
    $out = $next();
    report($ctx, 'mw', (array)($ctx->task['payload'] ?? []), ['trace' => Traces::$all[$id], 'output' => (object)$out]);
    return $out;
}

/** Inner middleware: wraps conf.mw's output; short-circuits conf.mw_skip without calling next. */
function m2(ExecutionContext $ctx, callable $next): mixed
{
    if (!in_array($ctx->task['name'] ?? '', MW_TASKS, true)) {
        return $next();
    }
    Traces::add((string)$ctx->task['id'], 'm2');
    if ($ctx->task['name'] === 'conf.mw_skip') {
        return ['skipped' => true];
    }
    return ['wrapped' => $next()];
}
// #endregion middleware

/** A parallel branch: sleeps 1.5 s and says when it ran, so the harness can see the branches overlap. */
function branch(mixed $i, ExecutionContext $ctx): array
{
    $start = now_ms();
    sleep_ms(1500);
    return ['start_ms' => $start, 'end_ms' => now_ms(), 'pid' => getmypid()];
}

// #region wf-non-retryable-error
/** A failure the `nonretry` workflow lists as non-retryable: a global class, so its reported error type is `CardDeclined`. */
final class CardDeclined extends RuntimeException
{
}
// #endregion wf-non-retryable-error

/** The `after` workflow's steps: says when it ran, so the harness can see a2 start after a1 ended. */
function timed(mixed $i, ExecutionContext $ctx): array
{
    $start = now_ms();
    sleep_ms(300);
    return ['start_ms' => $start, 'end_ms' => now_ms()];
}

// #region wf-heartbeat-activity
/** Attempt 1 never beats and is timed out by heartbeat_ms; a later attempt beats and finishes. */
function beating(mixed $i, ExecutionContext $ctx): array
{
    $attempt = (int)$ctx->task['attempt'];
    if ($attempt === 1) {
        sleep_ms(6000);
        return ['attempt' => $attempt];
    }
    for ($n = 0; $n < 10; $n++) {
        $ctx->heartbeat();
        sleep_ms(200);
    }
    return ['attempt' => $attempt];
}
// #endregion wf-heartbeat-activity

/** The `cond` workflow's first step: one false and one true flag for the next steps' `only_if`. */
function check(mixed $i, ExecutionContext $ctx): array
{
    return ['go' => false, 'yes' => true];
}

/** The `loop` workflow's step: counts up and asks for another run until n reaches 3. */
function count_up(mixed $i, ExecutionContext $ctx): array
{
    $n = (int)$i['n'] + 1;
    return ['n' => $n, 'more' => $n < 3];
}

/** Undoes the `waitsaga` timer: echoes the timer's output it was given. */
function release_hold(mixed $i, ExecutionContext $ctx): array
{
    return ['released_hold' => $i];
}

// #region wf-scope-activity
/** Runs until its scope is cancelled: `$ctx->heartbeat()` answers true once a cancel was asked for. */
function long_step(mixed $i, ExecutionContext $ctx): array
{
    for ($n = 0; $n < 150; $n++) {
        if ($ctx->heartbeat()) {
            return ['stopped' => true];
        }
        sleep_ms(200);
    }
    return ['stopped' => false];
}
// #endregion wf-scope-activity

// #region wf-update-handler
/** The `upd` workflow's `rename` update handler: its payload is the update's input. */
function rename_update(mixed $i, ExecutionContext $ctx): array
{
    return ['renamed' => $i['name']];
}
// #endregion wf-update-handler

function ok(mixed $i, ExecutionContext $ctx): array
{
    return ['ok' => true];
}

function charge(mixed $i, ExecutionContext $ctx): never
{
    throw new NonRetryableException('card declined');
}

function wf(string $kind): \JoobQ\WorkflowBlueprint
{
    return DSL::workflow('conf-' . $kind . '-' . LANG, taskQueue: WF_QUEUE);
}

$workflows = [
    // #region wf-steps
    wf('steps')
        ->step('a', fn ($i, $ctx) => ['doubled' => $i['x'] * 2, 'tenant' => $ctx->context['tenant_id'] ?? null], input: ['x' => DSL::input('x')])
        ->step('b', fn ($i, $ctx) => ['plus_one' => $i['v'] + 1], input: ['v' => DSL::output('a', 'doubled')]),
    // #endregion wf-steps
    // #region wf-retry
    wf('retry')->step('flaky', function ($i, $ctx) {
        $calls = (int)$ctx->task['attempt']; // the engine retries the step: its attempt number counts the calls
        if ($calls < 3) {
            throw new RuntimeException("flaky call {$calls}");
        }
        return ['calls' => $calls];
    }, retry: DSL::retryPolicy(attempts: 3, initialMs: 100)),
    // #endregion wf-retry
    // #region wf-saga
    wf('saga')
        ->step('reserve', fn ($i, $ctx) => ['reservation' => 'res-' . $i['probe']], input: ['probe' => DSL::input('probe')],
            compensate: DSL::compensation(fn ($i, $ctx) => ['released' => $i], DSL::output('reserve', 'reservation')))
        ->step('charge', fn ($i, $ctx) => throw new NonRetryableException('card declined')),
    // #endregion wf-saga
    // #region wf-parallel
    wf('parallel')
        ->parallel(fn ($b) => $b->step('p1', fn () => ['v' => 1])->step('p2', fn () => ['v' => 2]))
        ->step('join', fn ($i, $ctx) => ['sum' => $i['a'] + $i['b']], input: ['a' => DSL::output('p1', 'v'), 'b' => DSL::output('p2', 'v')]),
    // #endregion wf-parallel
    // #region wf-signal
    wf('signal')
        ->step('before', fn () => ['ok' => true])
        ->waitFor('approval', 'approve', 60000)
        ->step('after', fn ($i, $ctx) => ['approved_by' => $i['by']], input: ['by' => DSL::output('approval', 'by')]),
    // #endregion wf-signal
    // #region wf-timer
    wf('timer')->timer('pause', 3000)->step('after', fn () => ['now_ms' => now_ms()]),
    // #endregion wf-timer
    wf('resume')
        ->step('first', fn ($i, $ctx) => ['attempt' => (int)$ctx->task['attempt'], 'pid' => getmypid()])
        ->step('slow', function ($i, $ctx) {
            if ((int)$ctx->task['attempt'] === 1) {
                sleep_ms(60000);
            }
            return ['attempt' => (int)$ctx->task['attempt']];
        }, retry: DSL::retryPolicy(attempts: 3, initialMs: 100)),
    wf('overlap')->parallel(fn ($b) => $b->step('s1', 'branch')->step('s2', 'branch')),
    // #region wf-query
    wf('query')
        ->step('a', fn ($i, $ctx) => ['doubled' => $i['x'] * 2], input: ['x' => DSL::input('x')])
        ->waitFor('hold', 'release', 60000)
        ->step('b', fn () => ['ok' => true])
        ->query('doubled', DSL::output('a', 'doubled'))
        ->query('who', DSL::input('who'))
        ->query('released_by', DSL::output('hold', 'by')),
    // #endregion wf-query
    wf('blueprint')
        ->step('first', fn () => ['ok' => true], retry: DSL::retryPolicy(attempts: 2, initialMs: 100))
        ->parallel(fn ($b) => $b->step('left', fn () => ['ok' => true])->step('right', fn () => ['ok' => true]))
        ->waitFor('gate', 'go', 60000)
        ->step('last', fn () => ['ok' => true]),
    // #region wf-after
    wf('after')->parallel(fn ($b) => $b->step('a1', 'timed')->step('a2', 'timed', after: ['a1'])),
    // #endregion wf-after
    // #region wf-non-retryable
    wf('nonretry')->step('decline', fn () => throw new CardDeclined('card declined'),
        retry: DSL::retryPolicy(attempts: 5, initialMs: 10, nonRetryable: ['CardDeclined'])),
    // #endregion wf-non-retryable
    // #region wf-heartbeat
    wf('heartbeat')->step('beat', 'beating', heartbeatMs: 2500, retry: DSL::retryPolicy(attempts: 2, initialMs: 10)),
    // #endregion wf-heartbeat
    // #region wf-timeout
    DSL::workflow('conf-deadline-' . LANG, timeoutMs: 1500, taskQueue: WF_QUEUE)->step('slow', function () {
        sleep_ms(4000);
        return ['ok' => true];
    }),
    // #endregion wf-timeout
    // #region wf-only-if
    wf('cond')->step('check', 'check')->step('skipped', 'ok', onlyIf: DSL::output('check', 'go'))
        ->step('ran', 'ok', onlyIf: DSL::output('check', 'yes')),
    // #endregion wf-only-if
    // #region wf-child
    wf('parent')->step('pre', fn () => ['x' => 5])->child('kid', 'conf-steps-' . LANG, input: ['x' => DSL::output('pre', 'x')]),
    // #endregion wf-child
    // #region wf-continue-as-new
    wf('loop')->step('count', 'count_up', input: ['n' => DSL::input('n')])
        ->continueAsNew(input: ['n' => DSL::output('count', 'n')], onlyIf: DSL::output('count', 'more')),
    // #endregion wf-continue-as-new
    // #region wf-wait-compensation
    wf('waitsaga')->timer('hold', 300, compensate: DSL::compensation('release_hold', DSL::output('hold')))
        ->step('charge', 'charge'),
    // #endregion wf-wait-compensation
    // #region wf-scope
    wf('scoped')->scope('optional', fn ($s) => $s->step('long', 'long_step', heartbeatMs: 5000))
        ->step('after', 'ok'),
    wf('shield')->step('charge', 'charge')
        ->scope('cleanup', fn ($s) => $s->step('tidy', 'ok'), nonCancellable: true),
    // #endregion wf-scope
    // #region wf-update
    wf('upd')->waitFor('hold', 'go', 60000)
        ->update('rename', 'rename_update', validate: DSL::updateInput('name'), message: 'name is required')
        ->update('echo', result: ['got' => DSL::updateInput()]),
    // #endregion wf-update
    // #region wf-change-gate
    wf('gated')->change('fmt', max: 2)
        ->step('old_way', 'ok', gate: DSL::gate('fmt', max: 1))
        ->step('new_way', 'ok', gate: DSL::gate('fmt', min: 2)),
    // #endregion wf-change-gate
];

// What the test suite sets on its worker; the harness chooses the lease TTL (CONF_LEASE_TTL_MS).
$workerOptions = [
    'leaseTtlMs' => (int)(getenv('CONF_LEASE_TTL_MS') ?: 30000),
    'serviceName' => 'conformance-' . LANG,
    'concurrency' => 4,
    'onProcessStart' => fn () => Traces::started(),
];

const JOBS = [
    ContextJob::class, RetryJob::class, DeadJob::class, ExhaustJob::class, SealedJob::class,
    ProduceJob::class, RunAtJob::class, ProduceRunAtJob::class, OptJob::class, ProduceOptionsJob::class,
    SchedJob::class, RegisterSchedJob::class, RateLimitJob::class, UniqueSlowJob::class, ProduceUniqueJob::class,
    ReenqueueUniqueJob::class, BatchMemberJob::class, ProduceBatchJob::class, BatchDoneJob::class, SlowJob::class,
    WfClientJob::class, WfUpdateJob::class, MwJob::class, MwSkipJob::class,
];

/** What only the test suite needs on its worker: the two middlewares of the worker_middleware scenario. */
function suite_settings(JoobQWorker $worker): void
{
    $worker->use('m1')->use('m2'); // first registered = outermost
}

// #region worker
$client = new JoobQClient((string)getenv('JOOBQ_GATEWAY_URL'), (string)getenv('JOOBQ_SDK_TOKEN'));
$worker = new JoobQWorker($client, WORKER_ID, [QUEUE, WF_QUEUE], ...$workerOptions);
foreach (JOBS as $job) {
    $worker->registerJob($job);
}
foreach ($workflows as $w) {
    $worker->registerWorkflow($w);
}
suite_settings($worker); // test suite only: its middleware
$worker->run();
// #endregion worker
