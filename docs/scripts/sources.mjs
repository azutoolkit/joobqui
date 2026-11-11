// Readers of the repository's own files: the generators (generate.mjs) and the gates (check.mjs) share them, so a
// page and its check always see the same facts. Nothing here guesses: a source that cannot be parsed throws.
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import YAML from 'yaml';

export const DOCS = join(dirname(fileURLToPath(import.meta.url)), '..');
export const ROOT = join(DOCS, '..');
export const SITE = join(DOCS, 'site');

export const read = (path) => readFileSync(join(ROOT, path), 'utf8');
export const exists = (path) => existsSync(join(ROOT, path));
export const yaml = (path) => YAML.parse(read(path));

export function walk(dir, pred = () => true) {
  const out = [];
  if (!existsSync(dir)) return out;
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) {
      if (name === 'node_modules' || name === '.vitepress') continue;
      out.push(...walk(path, pred));
    } else if (pred(path)) out.push(path);
  }
  return out;
}

export const rel = (path) => relative(ROOT, path);

/** Escapes text for a VitePress page (Vue templates): `<`, `>` and `{{` outside code spans. */
export function md(text) {
  return String(text)
    .split(/(`[^`]*`)/)
    .map((part, i) => (i % 2 ? part : part.replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/\{\{/g, '&#123;&#123;')))
    .join('');
}
export const cell = (text) => md(text).replace(/\|/g, '\\|').replace(/\n/g, ' ');

// ---------------------------------------------------------------------------------------------------------------------
// Snippets: regions of the conformance workers (the same regular expressions VitePress uses to find them).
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

export const snippets = () => yaml('docs/snippets.yml');

/** Where a language's region of a group is: the language's worker file, or the file `sources` names for the group. */
export const snippetSource = (cfg, language, group) => ({ file: language.file, lang: language.lang, ...cfg.sources?.[group]?.[language.id] });

// ---------------------------------------------------------------------------------------------------------------------
// The API: the golden OpenAPI document (generated under a Pro licence, spec/golden/contract_spec.cr keeps it current).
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
 * The SDK gateway routes that answer 402 pro_required: a method of SdkGateway that raises ProRequired itself
 * (`client!`, `Pro.require!`, `workflow_reads!`, `raise ProRequired`) or calls one that does.
 */
export function gatedGatewayRoutes() {
  const gateway = read('src/services/api/resources/sdk_gateway.cr');
  const bodies = methods(gateway);
  const direct = /client!|Pro\.require!|workflow_reads!|raise ProRequired/;
  const gated = new Set(Object.keys(bodies).filter((n) => direct.test(bodies[n]) && !['client', 'workflow_reads'].includes(n.replace(/!$/, ''))));
  for (let grew = true; grew; ) {
    grew = false;
    for (const [n, body] of Object.entries(bodies)) {
      if (gated.has(n)) continue;
      if ([...gated].some((g) => new RegExp(`\\b${g.replace(/[!?]/g, '\\$&')}\\(`).test(body))) {
        gated.add(n);
        grew = true;
      }
    }
  }
  gated.delete("client!");
  gated.delete('workflow_reads!');
  const routes = [];
  const endpoints = read('src/endpoints/api/sdk_endpoints.cr');
  let route = null;
  for (const line of endpoints.split('\n')) {
    const v = line.match(/^\s*(get|post|put|delete|patch)\s+"([^"]+)"/);
    if (v) route = `${v[1].toUpperCase()} /api/v1${v[2]}`;
    const call = line.match(/@gateway\.([a-z_]+)\(/);
    if (call && route && gated.has(call[1])) routes.push({ route, method: call[1] });
  }
  return routes;
}

/** Console routes that exist only with a Pro licence: the resources Api::Server routes inside `if pro_client`, and the alerts. */
export function proOnlyConsoleRoutes() {
  const server = read('src/services/api/server.cr');
  const block = server.match(/\n(\s*)if pro_client\n([\s\S]*?)\n\1end\n/);
  if (!block) throw new Error('src/services/api/server.cr: no `if pro_client` block');
  const classes = [...block[2].matchAll(/Resources::(\w+)\.new/g)].map((m) => m[1]);
  if (!/alert_rules\.try\(&\.routes\(router\)\)/.test(server)) throw new Error('server.cr: alert routes registration not found');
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
// Errors: the error codes of frontend/docs/api-contract.md ("**Errors**"), the licence gate and the SDK contract.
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
  const gate = read('src/handlers/licensed_gate.cr');
  const messages = Object.fromEntries([...gate.matchAll(/when "([a-z_]+)"\s+then "([^"]+)"/g)].map((m) => [m[1], m[2]]));
  for (const m of gate.matchAll(/Failure\.new\((\d{3}), "([a-z_]+)"\)/g)) {
    if (codes.some((c) => c.code === m[2] && c.status === +m[1])) continue;
    codes.push({ status: +m[1], code: m[2], text: messages[m[2]] || '', source: 'src/handlers/licensed_gate.cr' });
  }
  return codes;
}

export const features = () => yaml('docs/features.yml');

// ---------------------------------------------------------------------------------------------------------------------
// Plans: what docs/tiers.yml declares, and what the code enforces (`Tier` in the licence contracts).
export const tiers = () => yaml('docs/tiers.yml').tiers;

/** The `Tier` enum of src/services/licensing/contracts.cr, read as written: each plan's limits, features and whether it is sold. */
export function crystalTiers() {
  const src = read('src/services/licensing/contracts.cr');
  const feature = {};
  for (const m of (/module Feature\n([\s\S]*?)\n  end/.exec(src)?.[1] || '').matchAll(/^\s+([A-Z_]+)\s*=\s*"([a-z_]+)"$/gm)) feature[m[1]] = m[2];
  const members = (/enum Tier\n([\s\S]*?)\n\s+def wire/.exec(src)?.[1] || '').split('\n').map((l) => l.trim()).filter((l) => /^[A-Z]\w*$/.test(l)).map((l) => l.toLowerCase());
  if (!members.length) throw new Error('enum Tier not found in contracts.cr');
  const value = (text) => {
    const v = text.trim();
    if (/^\d+$/.test(v)) return Number(v);
    if (v === 'true' || v === 'false') return v === 'true';
    if (/^\[\] of String/.test(v)) return [];
    const list = /^\[(.*)\]$/.exec(v);
    if (list) return list[1].split(',').map((x) => feature[x.trim().replace(/^Feature::/, '')] ?? x.trim()).sort();
    throw new Error(`cannot read the Tier value ${v}`);
  };
  const method = (name) => {
    const body = new RegExp(`def ${name.replace('?', '\\?')}[^\\n]*\\n\\s+case self\\n([\\s\\S]*?)\\n\\s+end\\n\\s+end`).exec(src)?.[1];
    if (body === undefined) throw new Error(`Tier#${name} not found in contracts.cr`);
    const out = {};
    for (const line of body.split('\n')) {
      const m = /^\s*in ([\w, ]+?)\s+then (.+)$/.exec(line);
      if (!m) continue;
      for (const id of m[1].split(',')) out[id.trim().toLowerCase()] = value(m[2].replace(/\s+#.*$/, ''));
    }
    return out;
  };
  const users = method('default_max_users');
  const deployments = method('default_max_deployments');
  const sso = method('default_sso_allowed');
  const features = method('default_features');
  const sold = method('sold?');
  return Object.fromEntries(members.map((id) => [id, { max_users: users[id], max_deployments: deployments[id], sso: sso[id], features: features[id], sold: sold[id] }]));
}
export const referenceData = () => yaml('docs/reference-data.yml');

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

export const LANGS = ['crystal', 'python', 'typescript', 'ruby', 'go', 'rust', 'java', 'php', 'dotnet'];
export const LABEL = { crystal: 'Crystal', python: 'Python', typescript: 'TypeScript', ruby: 'Ruby', go: 'Go', rust: 'Rust', java: 'Java', php: 'PHP', dotnet: '.NET' };
export const SDKS = LANGS.slice(1);

export function languagesOf(row) {
  const l = row.languages;
  if (Array.isArray(l)) return l;
  if (l === 'all') return LANGS;
  if (l === 'sdks') return SDKS;
  return [];
}
