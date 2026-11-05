import { describe, expect, it } from 'vitest'
import { createMockDriver } from '~/services/api/mockDriver'
import { classifyFrame, errorTone, formatTrace, frameLocation, groupFrames, traceOf } from '~/utils/stack-trace'

// The `error` JoobQ stores on a dead Crystal job (ErrorContext: inspect_with_backtrace, stripped, 20 lines).
const crystalJob = {
  jid: 'j1',
  queue: 'orders',
  error: {
    failed_at: '2026-11-05T10:00:00Z',
    message: 'Redis command timed out after 2.0s',
    error_class: 'Redis::CommandTimeoutError',
    cause: '',
    backtrace: [
      'Redis command timed out after 2.0s (Redis::CommandTimeoutError)',
      "from lib/redis/src/redis/connection.cr:87:9 in 'read'",
      "from src/services/inventory.cr:58:7 in 'reserve'",
      "from src/jobs/orders_job.cr:42:7 in 'perform'",
      "from lib/joobq/src/joobq/worker.cr:118:9 in 'handle_job_async'",
      "from /usr/share/crystal/src/fiber.cr:170:11 in 'run'",
      'from ???',
    ].join('\n'),
  },
}

// The `error` the SDK gateway stores for a failed SDK task (sdk_gateway.cr, fail_task).
const pythonJob = {
  jid: 'j2',
  error: {
    type: 'FraudModelUnavailable',
    message: 'risk model returned 504',
    retryable: true,
    sdk_language: 'Python',
    stack_frames: [
      { file: '/srv/billing/app.py', line: 118, function: 'perform' },
      { file: '/usr/local/lib/python3.12/site-packages/httpx/_client.py', line: 1014, function: 'send' },
      { file: '/usr/local/lib/python3.12/socket.py', line: 720, function: 'readinto' },
    ],
    raw_stacktrace: 'Traceback (most recent call last): ...',
  },
}

describe('traceOf', () => {
  it('reads a Crystal backtrace into class, message and file:line frames', () => {
    const trace = traceOf(crystalJob)!
    expect(trace.errorClass).toBe('Redis::CommandTimeoutError')
    expect(trace.message).toBe('Redis command timed out after 2.0s')
    expect(trace.language).toBe('crystal')
    expect(trace.cause).toBeNull()
    expect(trace.frames.map(frameLocation)).toEqual([
      'lib/redis/src/redis/connection.cr:87:9',
      'src/services/inventory.cr:58:7',
      'src/jobs/orders_job.cr:42:7',
      'lib/joobq/src/joobq/worker.cr:118:9',
      '/usr/share/crystal/src/fiber.cr:170:11',
      '???',
    ])
    expect(trace.frames.map((f) => f.fn)).toEqual(['read', 'reserve', 'perform', 'handle_job_async', 'run', null])
  })

  it('tells app frames from shards and the standard library', () => {
    expect(traceOf(crystalJob)!.frames.map((f) => f.origin)).toEqual(['library', 'app', 'app', 'library', 'stdlib', 'stdlib'])
  })

  it('takes class and message from the backtrace header when the fields are missing', () => {
    const trace = traceOf({ error: { backtrace: "Division by zero (DivisionByZeroError)\nfrom src/report.cr:7:3 in 'rate'" } })!
    expect(trace.errorClass).toBe('DivisionByZeroError')
    expect(trace.message).toBe('Division by zero')
    expect(trace.frames).toHaveLength(1)
  })

  it('reads the structured frames SDK workers report', () => {
    const trace = traceOf(pythonJob)!
    expect(trace.errorClass).toBe('FraudModelUnavailable')
    expect(trace.language).toBe('python')
    expect(trace.frames.map(frameLocation)).toEqual(['/srv/billing/app.py:118', '/usr/local/lib/python3.12/site-packages/httpx/_client.py:1014', '/usr/local/lib/python3.12/socket.py:720'])
    expect(trace.frames.map((f) => f.origin)).toEqual(['app', 'library', 'stdlib'])
    expect(trace.raw).toContain('Traceback')
  })

  it('shows only the message for jobs without a stored error, and nothing without either', () => {
    expect(traceOf({ jid: 'x', original_job_data: '{' }, 'Job could not be parsed')).toMatchObject({ message: 'Job could not be parsed', frames: [] })
    expect(traceOf({ jid: 'x' })).toBeNull()
    expect(traceOf(null)).toBeNull()
  })

  it('keeps the redaction the server applied: masked values pass through untouched', () => {
    const trace = traceOf({ error: { error_class: 'AuthError', message: 'login failed token=[REDACTED]', backtrace: "from src/a.cr:1:1 in 'x'" } })!
    expect(trace.message).toBe('login failed token=[REDACTED]')
    expect(formatTrace(trace)).toContain('token=[REDACTED]')
  })
})

describe('classifyFrame', () => {
  it.each([
    ['src/jobs/charge_job.cr', 'app'],
    ['lib/pg/src/pq/connection.cr', 'library'],
    ['/usr/share/crystal/src/json/lexer.cr', 'stdlib'],
    ['/app/node_modules/undici/lib/fetch/index.js', 'library'],
    ['node:internal/process/task_queues', 'stdlib'],
    ['/usr/local/go/src/runtime/asm_amd64.s', 'stdlib'],
    ['/go/pkg/mod/github.com/x/y@v1/y.go', 'library'],
    ['/var/www/vendor/guzzlehttp/guzzle/src/Client.php', 'library'],
    ['/app/src/Invoices/Renderer.php', 'app'],
  ] as const)('%s is %s', (file, origin) => {
    expect(classifyFrame(file)).toBe(origin)
  })

  it('counts JDK and .NET runtime frames by their function name', () => {
    expect(classifyFrame('Thread.java', 'java.lang.Thread.run')).toBe('stdlib')
    expect(classifyFrame('App.java', 'App.screenEntity')).toBe('app')
  })
})

describe('formatting', () => {
  it('copies class, message and one frame per line', () => {
    expect(formatTrace(traceOf(crystalJob)!).split('\n').slice(0, 3)).toEqual([
      'Redis::CommandTimeoutError: Redis command timed out after 2.0s',
      '  at read (lib/redis/src/redis/connection.cr:87:9)',
      '  at reserve (src/services/inventory.cr:58:7)',
    ])
  })

  it('groups runs of non-app frames so the view can fold them', () => {
    const groups = groupFrames(traceOf(crystalJob)!.frames)
    expect(groups.map((g) => [g.app, g.frames.length])).toEqual([[false, 1], [true, 2], [false, 3]])
    expect(groups.flatMap((g) => g.frames.map((f) => f.index))).toEqual([0, 1, 2, 3, 4, 5])
  })

  it('tones key problems as warnings, failures as errors', () => {
    expect(errorTone('Redis command timed out')).toBe('danger')
    expect(errorTone('payload decryption failed')).toBe('warning')
    expect(errorTone('anything', false)).toBe('warning')
  })
})

describe('mock dead letters', () => {
  it('carry a realistic trace for every readable entry, Crystal and SDK alike', async () => {
    const api = createMockDriver({ latencyMs: [0, 0] })
    const { items } = await api.dlq.list({ limit: 100 })
    const traces = items.filter((e) => e.redrivable).map((e) => traceOf(e.job, e.error)!)
    expect(traces.every((t) => t.errorClass && t.frames.some((f) => f.origin === 'app'))).toBe(true)
    expect(new Set(traces.map((t) => t.language)).size).toBeGreaterThan(1)
  })
})
