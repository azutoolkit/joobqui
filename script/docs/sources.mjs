// Readers of the repository's own files: the generators (generate.mjs) and the gates (check.mjs) share them, so a
// page and its check always see the same facts. Nothing here guesses: a source that cannot be parsed throws.
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import YAML from 'yaml';

// HERE holds this tooling and its data files (script/docs); DOCS holds the pages (docs/), which the documentation portal
// reads as they are committed.
export const HERE = dirname(fileURLToPath(import.meta.url));
export const ROOT = join(HERE, '..', '..');
export const DOCS = join(ROOT, 'docs');

export const read = (path) => readFileSync(join(ROOT, path), 'utf8');
export const exists = (path) => existsSync(join(ROOT, path));
export const yaml = (path) => YAML.parse(read(path));

export function walk(dir, pred = () => true) {
  const out = [];
  if (!existsSync(dir)) return out;
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) {
      if (name === 'node_modules') continue;
      out.push(...walk(path, pred));
    } else if (pred(path)) out.push(path);
  }
  return out;
}

export const rel = (path) => relative(ROOT, path);

/** Escapes text for a page (the portal compiles pages as Vue templates): `<`, `>` and `{{` outside code spans. */
export function md(text) {
  return String(text)
    .split(/(`[^`]*`)/)
    .map((part, i) => (i % 2 ? part : part.replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/\{\{/g, '&#123;&#123;')))
    .join('');
}
export const cell = (text) => md(text).replace(/\|/g, '\\|').replace(/\n/g, ' ');

// ---------------------------------------------------------------------------------------------------------------------
// Snippets: regions of the conformance workers.
const REGION = [
  [/^\/\/ ?#?region ([\w*-]+)$/, (n) => new RegExp(`^\\/\\/ ?#?endregion ${n}$`)],
  [/^# ?region ([\w*-]+)$/, (n) => new RegExp(`^# ?endregion ${n}$`)],
  [/^<!-- #?region ([\w*-]+) -->$/, (n) => new RegExp(`^<!-- #?endregion ${n} -->$`)],
];

export function regions(file) {
  const lines = read(file).split('\n');
  const found = {};
  lines.forEach((line, i) => {
    for (const [start, end] of REGION) {
      const m = start.exec(line.trim());
      if (!m) continue;
      const name = m[1];
      const stop = lines.findIndex((l, j) => j > i && end(name).test(l.trim()));
      if (stop < 0) throw new Error(`${file}: region ${name} has no end`);
      found[name] = { start: i + 2, end: stop };
    }
  });
  return found;
}

/** The code of a region, as a page shows it: without the markers of regions nested in it, and without the indentation
 *  its lines share. */
export function regionText(file, name) {
  const region = regions(file)[name];
  if (!region) throw new Error(`${file}: no region ${name}`);
  const marker = (line) => /^(?:\/\/|#|<!--) ?#?(?:end)?region [\w*-]+(?: -->)?$/.test(line.trim());
  const lines = read(file).split('\n').slice(region.start - 1, region.end).filter((line) => !marker(line));
  const indent = Math.min(...lines.filter((l) => l.trim()).map((l) => l.match(/^[ \t]*/)[0].length));
  return lines.map((l) => l.slice(Number.isFinite(indent) ? indent : 0)).join('\n').replace(/\s+$/, '');
}

export const snippets = () => yaml('script/docs/snippets.yml');

/** Where a language's region of a group is: the language's worker file, or the file `sources` names for the group
 *  (with `whole: true`, that file from its first line to its last, not a region of it). */
export const snippetSource = (cfg, language, group) => ({ file: language.file, lang: language.lang, ...cfg.sources?.[group]?.[language.id] });

// ---------------------------------------------------------------------------------------------------------------------
// The API: the golden OpenAPI document (spec/golden/contract_spec.cr keeps it current).
export const openapi = () => JSON.parse(read('spec/golden/openapi.json'));

export function operations() {
  const doc = openapi();
  const ops = [];
  for (const [path, byMethod] of Object.entries(doc.paths)) {
    for (const [method, op] of Object.entries(byMethod)) {
      ops.push({ method: method.toUpperCase(), path, colon: path.replace(/\{(\w+)\}/g, ':$1'), op });
    }
  }
  return { doc, ops };
}

/** `struct X` → `{verb, path}` for every endpoint struct under src/endpoints/api, keyed `Module::Struct`. */
export function endpointRoutes() {
  const map = {};
  for (const file of walk(join(ROOT, 'src/endpoints/api'), (p) => p.endsWith('.cr'))) {
    let mod = null;
    let struct = null;
    for (const line of readFileSync(file, 'utf8').split('\n')) {
      const m = line.match(/^\s*module\s+(?:JoobQUI::Api::)?Endpoints::(\w+)/);
      if (m) mod = m[1];
      const s = line.match(/^\s*struct\s+(\w+)/);
      if (s) struct = s[1];
      const v = line.match(/^\s*(get|post|put|delete|patch)\s+"([^"]+)"/);
      if (v && mod && struct && !map[`${mod}::${struct}`]) map[`${mod}::${struct}`] = { verb: v[1].toUpperCase(), path: `/api/v1${v[2]}` };
    }
  }
  return map;
}

/** Splits a Crystal file into its methods: name → body (from `def` to the next `def` at the same indentation). */
function methods(source) {
  const out = {};
  const lines = source.split('\n');
  let name = null;
  let indent = 0;
  let body = [];
  const flush = () => name && (out[name] = (out[name] || '') + body.join('\n'));
  for (const line of lines) {
    const m = line.match(/^(\s*)(?:private |protected )?def (?:self\.)?([a-z_!?]+)/);
    if (m && (name === null || m[1].length <= indent)) {
      flush();
      name = m[2];
      indent = m[1].length;
      body = [];
    } else body.push(line.replace(/(^|\s)#(?!\{).*$/, '$1'));
  }
  flush();
  return out;
}

/**
 * A call of method `name` in a Crystal body: `name(`, or, for a `!` method, also the bare call that is a statement of its
 * own (`require_batches!` alone on its line, or before `if`/`unless`). Not a symbol (`:name`), another receiver's method
 * (`x.name`), a longer name (`name_more`) or the name inside a string.
 */
function calls(name) {
  const quoted = name.replace(/[!?]/g, '\\$&');
  const bare = name.endsWith('!') ? `|^\\s*${quoted}(?:\\s*$|\\s+(?:if|unless)\\b)` : '';
  return new RegExp(`(?<![\\w.:"'])${quoted}\\(${bare}`, 'm');
}

/**
 * The files of src/ whose code (comments apart) still answers `pro_required`. JoobQ Pro is part of the `joobq` shard
 * from JoobQ 0.9.0 and needs no key, so the server gates no route on one and this is empty; the pages say that no
 * route answers `402 pro_required`, and the check fails when a file here says otherwise.
 */
export function proRequiredInSource() {
  const uncommented = (line) => line.replace(/(^|\s)#(?!\{).*$/, '$1');
  return walk(join(ROOT, 'src'), (p) => p.endsWith('.cr'))
    .filter((file) => /pro_required|ProRequired/.test(readFileSync(file, 'utf8').split('\n').map(uncommented).join('\n')))
    .map(rel);
}

/**
 * The SDK gateway routes of JoobQ Pro features: a method of SdkGateway that takes the workflow engine's client
 * (`client!`), the console's workflow resources (`workflow_reads!`, `@workflow_lifecycle`, `@attribute_routes`), the
 * engine's schedules (`@workflow_schedules`), the rate limiter (`JoobQPro::RateLimiter`) or a batch's record
 * (`@batches.create`, `@batches.status`), or calls one that does. None of them is gated: the server serves them all.
 * (Polling and settling a task are not here: every worker does that, for jobs and for workflow steps.)
 */
export function proGatewayRoutes() {
  const gateway = read('src/services/api/resources/sdk_gateway.cr');
  const bodies = methods(gateway);
  const plumbing = ['initialize', 'client!', 'workflow_reads!'];
  const direct = /client!|workflow_reads!|@workflow_lifecycle|@attribute_routes|@workflow_schedules|JoobQPro::RateLimiter|@batches\.(?:create|status)\b/;
  const pro = new Set(Object.keys(bodies).filter((n) => direct.test(bodies[n]) && !plumbing.includes(n)));
  for (let grew = true; grew; ) {
    grew = false;
    for (const [n, body] of Object.entries(bodies)) {
      if (pro.has(n) || plumbing.includes(n)) continue;
      if ([...pro].some((g) => calls(g).test(body))) {
        pro.add(n);
        grew = true;
      }
    }
  }
  const routes = [];
  const endpoints = read('src/endpoints/api/sdk_endpoints.cr');
  let route = null;
  for (const line of endpoints.split('\n')) {
    const v = line.match(/^\s*(get|post|put|delete|patch)\s+"([^"]+)"/);
    if (v) route = `${v[1].toUpperCase()} /api/v1${v[2]}`;
    const call = line.match(/@gateway\.([a-z_]+)\(/);
    if (call && route && pro.has(call[1])) routes.push({ route, method: call[1] });
  }
  return routes;
}

/** The console routes of JoobQ Pro features: the workflow resources Api::Server builds on the engine, and the alerts. */
export function proConsoleRoutes() {
  const server = read('src/services/api/server.cr');
  const classes = [...new Set([...server.matchAll(/Resources::(Workflow\w*|SearchAttributeRoutes)\.new/g)].map((m) => m[1]))];
  if (!classes.includes('Workflows')) throw new Error('src/services/api/server.cr: the workflow resources were not found');
  if (!/alert_rules\.routes\(router\)/.test(server)) throw new Error('server.cr: alert routes registration not found');
  classes.push('Alerts');
  const routes = endpointRoutes();
  const out = [];
  for (const cls of classes) {
    const file = walk(join(ROOT, 'src/services/api/resources'), (p) => p.endsWith('.cr')).find((f) =>
      new RegExp(`class ${cls}\\b`).test(readFileSync(f, 'utf8')));
    if (!file) throw new Error(`no resource file defines ${cls}`);
    const text = readFileSync(file, 'utf8');
    for (const m of text.matchAll(/Endpoints::(\w+)::(\w+)\.new/g)) {
      const r = routes[`${m[1]}::${m[2]}`];
      if (r) out.push({ ...r, resource: cls });
    }
    for (const m of text.matchAll(/router\.(get|post|put|delete)\("#\{Handler::PREFIX\}([^"]+)"/g)) {
      out.push({ verb: m[1].toUpperCase(), path: `/api/v1${m[2]}`, resource: cls });
    }
  }
  const seen = new Set();
  return out.filter((r) => !seen.has(`${r.verb} ${r.path}`) && seen.add(`${r.verb} ${r.path}`));
}

// ---------------------------------------------------------------------------------------------------------------------
// Configuration: deploy/selfhosted.env.example ("every variable the code reads is listed here").
export function envFile(path) {
  const rows = [];
  let section = 'General';
  let buffer = [];
  let last = null;
  const lines = read(path).split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (/^# -{10,}/.test(line)) {
      const title = lines[i + 1]?.replace(/^#\s*/, '').trim();
      if (title && !/^-+$/.test(title) && /^# -{10,}/.test(lines[i + 2] || '')) {
        section = title;
        i += 2;
      }
      buffer = [];
      last = null;
      continue;
    }
    const v = line.match(/^(#\s?)?([A-Z][A-Z0-9_]+)=(.*)$/);
    if (v) {
      const entry = { name: v[2], value: v[3].trim(), set: !v[1] };
      if (buffer.length || !last) {
        last = { section, vars: [entry], text: buffer.join('\n').trim() };
        rows.push(last);
      } else last.vars.push(entry);
      buffer = [];
      continue;
    }
    if (line.startsWith('#')) {
      buffer.push(line.replace(/^#\s?/, ''));
      continue;
    }
    if (!line.trim()) {
      buffer = buffer.length ? buffer : [];
      last = buffer.length ? last : null;
    }
  }
  return rows;
}

/** Every SCREAMING_CASE name the self-hosted code reads through ENV or a helper, as a string literal in src/. */
export function envNamesInSource() {
  const names = new Set();
  for (const file of walk(join(ROOT, 'src'), (p) => p.endsWith('.cr'))) {
    for (const m of readFileSync(file, 'utf8').matchAll(/"((?:JOOBQUI|JOOBQ|REDIS|SMTP)_[A-Z0-9_]+)"/g)) names.add(m[1]);
  }
  return names;
}

// ---------------------------------------------------------------------------------------------------------------------
// CLI: the USAGE text of JoobQUI::Cli and the command names its `run` dispatches.
export function cliTasks() {
  const source = read('src/cli/self_hosted_cli.cr');
  const usage = source.match(/USAGE = <<-TEXT\n([\s\S]*?)\n\s*TEXT/);
  if (!usage) throw new Error('src/cli/self_hosted_cli.cr: USAGE not found');
  const tasks = [];
  for (const line of usage[1].split('\n').slice(1)) {
    const m = line.match(/^\s{1,10}([a-z]+:[a-z:]+(?: \S+)*?)\s{3,}(\S.*)$/);
    if (m) tasks.push({ usage: m[1].trim(), text: m[2].trim() });
    else if (tasks.length && line.trim()) tasks[tasks.length - 1].text += ` ${line.trim()}`;
  }
  const dispatched = [...source.matchAll(/when "([a-z]+:[a-z:]+)"\s+then/g)].map((m) => m[1]);
  return { tasks, dispatched };
}

// ---------------------------------------------------------------------------------------------------------------------
// Errors: the error codes of frontend/docs/api-contract.md ("**Errors**") and of the SDK gateway's gate.
const SDK_GATE = 'src/handlers/sdk_gate.cr';

export function errorCodes() {
  const contract = read('frontend/docs/api-contract.md');
  const para = contract.match(/\*\*Errors\*\* ([\s\S]*?)\n\n/);
  if (!para) throw new Error('api-contract.md: Errors paragraph not found');
  const text = para[1].replace(/\n/g, ' ');
  const codes = [];
  const re = /`(\d{3}) ([a-z_]+)`/g;
  const hits = [...text.matchAll(re)];
  hits.forEach((m, i) => {
    const end = i + 1 < hits.length ? hits[i + 1].index : text.length;
    const rest = text.slice(m.index + m[0].length, end).replace(/\s*·\s*$/, '').trim().replace(/^\((.*)\)$/s, '$1');
    codes.push({ status: +m[1], code: m[2], text: rest, source: 'frontend/docs/api-contract.md' });
  });
  // The gate refuses with `Refused.new(status, "code", ...)`; its MESSAGES table holds the text of each code.
  const gate = read(SDK_GATE);
  const messages = Object.fromEntries([...gate.matchAll(/"([a-z_]+)"\s*=>\s*"([^"]+)"/g)].map((m) => [m[1], m[2]]));
  const refusals = [...gate.matchAll(/Refused\.new\((\d{3}), "([a-z_]+)"/g)];
  if (!refusals.length) throw new Error(`${SDK_GATE}: no Refused.new(status, "code") found`);
  for (const m of refusals) {
    if (codes.some((c) => c.code === m[2] && c.status === +m[1])) continue;
    codes.push({ status: +m[1], code: m[2], text: messages[m[2]] || '', source: SDK_GATE });
  }
  return codes;
}

export const features = () => yaml('script/docs/features.yml');
export const referenceData = () => yaml('script/docs/reference-data.yml');
// The registry of JQ codes (errors/codes.json): every layer's codes, retired ones included.
export const errorRegistry = () => JSON.parse(read('errors/codes.json'));
// The settings the console offers: the output of `joobqui-selfhosted settings:catalog --json`, committed (a spec keeps
// it current), so the docs build needs no Crystal toolchain.
export const settingsCatalog = () => JSON.parse(read('script/docs/settings.json'));

// ---------------------------------------------------------------------------------------------------------------------
// The conformance matrix: the scenarios script/sdk-conformance runs, and the ones it marks n/a for the Crystal reference.
export function conformance() {
  const script = read('script/sdk-conformance');
  const list = script.match(/SCENARIOS = \[([\s\S]*?)\]/);
  const langs = script.match(/LANGUAGES = \[([^\]]*)\]/);
  if (!list || !langs) throw new Error('script/sdk-conformance: SCENARIOS or LANGUAGES not found');
  const scenarios = [...list[1].matchAll(/"([a-z_]+)"/g)].map((m) => m[1]);
  const languages = [...langs[1].matchAll(/"([a-z]+)"/g)].map((m) => m[1]);
  const nativeNa = {};
  const lines = script.split('\n');
  lines.forEach((line, i) => {
    const d = line.match(/^\s+def ([a-z_]+)\(self\)/);
    if (!d || !scenarios.includes(d[1])) return;
    for (let j = i + 1; j < Math.min(i + 8, lines.length); j++) {
      if (/^\s+def /.test(lines[j])) break;
      const na = lines[j].match(/raise NotApplicable\("([^"]+)"\)/);
      if (na && /self\.native/.test(lines.slice(i, j).join('\n'))) nativeNa[d[1]] = na[1];
    }
  });
  const gaps = JSON.parse(read('examples/conformance/known-gaps.json'));
  return { scenarios, languages, nativeNa, gaps };
}

export const LANGS = ['crystal', 'python', 'typescript', 'ruby', 'go', 'rust', 'java', 'php', 'dotnet', 'elixir'];
export const LABEL = { crystal: 'Crystal', python: 'Python', typescript: 'TypeScript', ruby: 'Ruby', go: 'Go', rust: 'Rust', java: 'Java', php: 'PHP', dotnet: '.NET', elixir: 'Elixir' };
export const SDKS = LANGS.slice(1);

export function languagesOf(row) {
  const l = row.languages;
  if (Array.isArray(l)) return l;
  if (l === 'all') return LANGS;
  if (l === 'sdks') return SDKS;
  return [];
}
