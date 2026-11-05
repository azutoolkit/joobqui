// Reads the failure a dead job carries and turns it into something worth looking at.
//
// The DLQ API returns the stored job, redacted by the server (`JobPayload.redact`: secret-looking keys masked,
// `key=value` secrets masked inside every string), so everything here is already safe to show and copy. Two shapes
// exist under `job.error`:
//   - Crystal workers (JoobQ `ErrorContext`): `error_class`, `message`, `backtrace` (the text of
//     `inspect_with_backtrace`: "message (Class)" then "from file:line:col in 'method'" lines), `cause`
//   - SDK workers (the gateway's `POST /sdk/tasks/:token/fail`): `type`, `message`, `sdk_language`,
//     `stack_frames` ([{file, line, function}]) and `raw_stacktrace`

export type FrameOrigin = 'app' | 'library' | 'stdlib'

export interface TraceFrame {
  file: string
  line: number | null
  column: number | null
  fn: string | null
  origin: FrameOrigin
}

export interface ParsedTrace {
  errorClass: string | null
  message: string | null
  /** `crystal` for JoobQ's own workers, else the SDK's language. */
  language: string
  frames: TraceFrame[]
  /** The trace as the worker reported it, when it had text (shown when no frame could be read). */
  raw: string | null
  cause: string | null
}

const text = (v: unknown): string | null => (typeof v === 'string' && v.trim() !== '' ? v : null)
const record = (v: unknown): Record<string, unknown> | null => (v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : null)

// Paths that belong to the runtime or to dependencies, per language. Anything else is the app's own code.
const STDLIB: RegExp[] = [
  /(^|\/)crystal\/src\//, // /usr/share/crystal/src, /usr/lib/crystal/src, ~/.crystal/src
  /^\/usr\/(share|lib|local\/lib)\/crystal\//,
  /(^|\/)lib\/python3(\.\d+)?\//, // /usr/lib/python3.12/
  /^<frozen /, // <frozen importlib._bootstrap>
  /^node:/, // node:internal/...
  /(^|\/)lib\/ruby\/\d/, // /usr/lib/ruby/3.3.0/
  /(^|\/)go\/src\//, /^\/usr\/local\/go\//, /(^|\/)libexec\/src\//,
  /^\/rustc\//, /(^|\/)library\/(std|core|alloc)\/src\//,
  /^(java|javax|jdk|sun)\./, /^java\.base\//,
  /^System\./, /^Microsoft\./,
]
// Checked before STDLIB: dependency folders sit inside runtime folders (lib/python3.12/site-packages).
const LIBRARY: RegExp[] = [
  /(^|\/)(site|dist)-packages\//,
  /(^|\/)node_modules\//,
  /(^|\/)gems\//, /(^|\/)vendor\/bundle\//,
  /(^|\/)pkg\/mod\//, // Go modules
  /(^|\/)\.cargo\/registry\//,
  /(^|\/)vendor\//, // PHP composer, vendored SDKs
  /(^|\/)\.m2\//, /(^|\/)gradle\//,
  /(^|\/)joobq[-_]?sdk/i, /(^|\/)sdks\//, // the JoobQ SDK itself
]

// Crystal shards: lib/<shard>/src/... (after STDLIB, which owns .../lib/crystal/src/).
const CRYSTAL_SHARD = /(^|\/)lib\/[^/]+\/src\//

/** Whether a frame is the app's own code, a dependency's, or the language runtime's. */
export function classifyFrame(file: string, fn: string | null = null): FrameOrigin {
  const where = file.trim()
  if (where === '' || where === '???') return 'stdlib'
  if (LIBRARY.some((re) => re.test(where))) return 'library'
  if (STDLIB.some((re) => re.test(where)) || (fn !== null && /^(java|jdk|System)\./.test(fn))) return 'stdlib'
  if (CRYSTAL_SHARD.test(where)) return 'library'
  return 'app'
}

// "from src/jobs/charge_job.cr:42:7 in 'perform'"  (the "from " prefix is optional)
const CRYSTAL_FRAME = /^(?:from\s+)?(.+?):(\d+)(?::(\d+))?(?:\s+in\s+'?([^']*)'?)?\s*$/
// "message (Error::Class)" on the first line of inspect_with_backtrace
const CRYSTAL_HEADER = /^(.*)\s\(([A-Z][\w:]*)\)$/

function parseCrystal(backtrace: string): { header: string | null; frames: TraceFrame[]; rest: string[] } {
  const frames: TraceFrame[] = []
  const rest: string[] = []
  let header: string | null = null
  for (const [i, raw] of backtrace.split('\n').entries()) {
    const line = raw.trim()
    if (!line) continue
    if (line === 'from ???' || line === '???') {
      frames.push({ file: '???', line: null, column: null, fn: null, origin: 'stdlib' })
      continue
    }
    const m = line.match(CRYSTAL_FRAME)
    if (m && (line.startsWith('from ') || /\.cr:\d/.test(line))) {
      const file = m[1]!
      const fn = m[4]?.trim() || null
      frames.push({ file, line: Number(m[2]), column: m[3] ? Number(m[3]) : null, fn, origin: classifyFrame(file, fn) })
    } else if (i === 0 && frames.length === 0) header = line
    else rest.push(line)
  }
  return { header, frames, rest }
}

/** The failure of a stored job (`DlqEntry.job`, `JobInfo.job`), or null when it has none. */
export function traceOf(job: unknown, fallbackMessage: string | null = null): ParsedTrace | null {
  const error = record(record(job)?.error)
  if (!error) return fallbackMessage ? { errorClass: null, message: fallbackMessage, language: 'crystal', frames: [], raw: null, cause: null } : null

  const sdkFrames = Array.isArray(error.stack_frames) ? error.stack_frames : null
  if (sdkFrames || text(error.sdk_language)) {
    const frames = (sdkFrames ?? []).flatMap((f): TraceFrame[] => {
      const frame = record(f)
      const file = text(frame?.file)
      if (!frame || !file) return []
      const line = typeof frame.line === 'number' && frame.line > 0 ? frame.line : null
      const fn = text(frame.function)
      return [{ file, line, column: null, fn, origin: classifyFrame(file, fn) }]
    })
    return {
      errorClass: text(error.type),
      message: text(error.message) ?? fallbackMessage,
      language: (text(error.sdk_language) ?? 'unknown').toLowerCase(),
      frames,
      raw: text(error.raw_stacktrace),
      cause: null,
    }
  }

  const backtrace = text(error.backtrace)
  const parsed = backtrace ? parseCrystal(backtrace) : { header: null, frames: [], rest: [] }
  let errorClass = text(error.error_class)
  let message = text(error.message) ?? fallbackMessage
  const header = parsed.header?.match(CRYSTAL_HEADER)
  if (header) {
    errorClass ??= header[2]!
    message ??= header[1]!
  } else if (parsed.header && !message) message = parsed.header
  return {
    errorClass,
    message,
    language: 'crystal',
    frames: parsed.frames,
    raw: backtrace,
    cause: text(error.cause) ?? (parsed.rest.find((l) => /^Caused by:/i.test(l)) ?? null),
  }
}

/** `file:line` (or `file:line:column`), as editors and terminals link it. */
export function frameLocation(frame: TraceFrame): string {
  if (frame.line === null) return frame.file
  return frame.column === null ? `${frame.file}:${frame.line}` : `${frame.file}:${frame.line}:${frame.column}`
}

/** Consecutive frames of the same kind outside the app, so the view can fold them. */
export function groupFrames(frames: TraceFrame[]): { app: boolean; frames: { frame: TraceFrame; index: number }[] }[] {
  const groups: { app: boolean; frames: { frame: TraceFrame; index: number }[] }[] = []
  frames.forEach((frame, index) => {
    const app = frame.origin === 'app'
    const last = groups[groups.length - 1]
    if (last && last.app === app) last.frames.push({ frame, index })
    else groups.push({ app, frames: [{ frame, index }] })
  })
  return groups
}

/** The text put on the clipboard: class and message, then one frame per line. */
export function formatTrace(trace: ParsedTrace): string {
  const head = [trace.errorClass, trace.message].filter(Boolean).join(': ') || 'Unknown error'
  if (trace.frames.length === 0) return trace.raw && trace.raw !== trace.message ? `${head}\n${trace.raw}` : head
  const lines = trace.frames.map((f) => `  at ${f.fn ? `${f.fn} ` : ''}(${frameLocation(f)})`)
  return [head, ...lines, ...(trace.cause ? [`Caused by: ${trace.cause.replace(/^Caused by:\s*/i, '')}`] : [])].join('\n')
}

/** How the error cell is toned: decryption and unreadable payloads are a key problem, not a code failure. */
export function errorTone(message: string | null, redrivable = true): 'danger' | 'warning' {
  if (!redrivable) return 'warning'
  return message && /decrypt|could not be parsed|undecryptable/i.test(message) ? 'warning' : 'danger'
}
