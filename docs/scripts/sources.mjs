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
// Errors: the error codes of frontend/docs/api-contract.md ("**Errors**").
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
  return codes;
}

export const features = () => yaml('docs/features.yml');
export const referenceData = () => yaml('docs/reference-data.yml');
// The settings the console offers: the output of `joobqui-selfhosted settings:catalog --json`, committed (a spec keeps
// it current), so the docs build needs no Crystal toolchain.
export const settingsCatalog = () => JSON.parse(read('docs/reference-data/settings.json'));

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
