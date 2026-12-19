// The documentation gates. Run after generate.mjs (npm run check, or script/docs-check from the repository root):
//   features   every docs/features.yml row has a page; a Pro row's page carries <ProNote />; a "coming" row's page says so;
//              every conformance scenario a row names exists, and every scenario is named by a row
//   pro        no file of src/ answers 402 pro_required (JoobQ Pro needs no key from JoobQ 0.9.0, and the pages say so);
//              the SDK gateway routes of JoobQ Pro features are exactly those docs/reference-data.yml describes, and
//              every console route of a JoobQ Pro feature is in the OpenAPI document
//   snippets   every group's region exists in every worker that is not marked missing; every include names a group
//   drift      every variable read in src/ is documented; every CLI task and command is documented; every documented
//              error code is in src/, or is listed as retired (docs/reference-data.yml errors_retired) and is not;
//              every SDK gateway route and every public method of the reference SDK is mentioned
//   images     every <Screenshot name> has its -light.webp and -dark.webp in site/public/screenshots/ and an alt text; every
//              Markdown image has an alt text and a file that exists; every screenshot file is shown by some page
//   links      every relative link and anchor of a hand-written page resolves; every GitHub link to this repository names
//              a file that exists
// Exit status 0 when every gate passes, 1 otherwise (each failure is printed).
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import * as S from './sources.mjs';

const failures = [];
const fail = (gate, message) => failures.push(`[${gate}] ${message}`);

const pages = S.walk(S.SITE, (p) => p.endsWith('.md'));
const generated = new Set(['reference/configuration.md', 'reference/rest-api.md', 'reference/cli.md', 'reference/errors.md',
  'reference/roles.md', 'reference/feature-matrix.md', 'reference/pro-index.md'].map((p) => join(S.SITE, p)));
const handWritten = pages.filter((p) => !generated.has(p) && !p.startsWith(join(S.SITE, 'snippets')));
const text = (p) => readFileSync(p, 'utf8');
const allText = handWritten.map(text).join('\n');

// --- features ----------------------------------------------------------------------------------------------------------
const { scenarios } = S.conformance();
const named = new Set();
for (const row of S.features()) {
  for (const key of ['id', 'name', 'tier', 'page', 'status', 'languages']) if (row[key] === undefined) fail('features', `${row.id}: no ${key}`);
  if (!['core', 'pro'].includes(row.tier)) fail('features', `${row.id}: tier must be core or pro`);
  if (!['shipped', 'coming'].includes(row.status)) fail('features', `${row.id}: status must be shipped or coming`);
  const page = join(S.SITE, row.page);
  if (!existsSync(page)) {
    fail('features', `${row.id}: page ${row.page} does not exist`);
    continue;
  }
  const body = text(page);
  if (row.tier === 'pro' && !body.includes('<ProNote') && !/<Badge type="warning" text="Pro"/.test(body)) {
    fail('features', `${row.id}: ${row.page} is a JoobQ Pro feature's page but has no <ProNote /> badge`);
  }
  if (row.status === 'coming' && !/coming|not released|Not released/i.test(body)) fail('features', `${row.id}: ${row.page} does not say it is coming`);
  for (const s of row.conformance || []) {
    if (!scenarios.includes(s)) fail('features', `${row.id}: no conformance scenario ${s}`);
    named.add(s);
  }
}
for (const s of scenarios) if (!named.has(s)) fail('features', `conformance scenario ${s} is named by no docs/features.yml row`);

// --- pro ------------------------------------------------------------------------------------------------------------------
const notes = S.referenceData().pro_gateway_routes || {};
const proRoutes = new Set(S.proGatewayRoutes().map((g) => g.route));
for (const file of S.proRequiredInSource()) fail('pro', `${file} answers pro_required, but the pages say no route does (JoobQ Pro needs no key from JoobQ 0.9.0): describe when on the Pro pages and in the Pro features index`);
for (const r of proRoutes) if (!notes[r]) fail('pro', `${r} is a JoobQ Pro route of the SDK gateway but docs/reference-data.yml (pro_gateway_routes) does not say what it does`);
for (const r of Object.keys(notes)) if (!proRoutes.has(r)) fail('pro', `docs/reference-data.yml describes ${r}, which is no JoobQ Pro route of the SDK gateway in the code`);
const golden = S.operations().ops.map((o) => `${o.method} ${o.colon}`.replace(/:\w+/g, ':_'));
for (const r of S.proConsoleRoutes()) {
  if (!golden.includes(`${r.verb} ${r.path}`.replace(/:\w+/g, ':_'))) fail('pro', `${r.verb} ${r.path} (${r.resource}) is not in spec/golden/openapi.json`);
}
const proIndex = join(S.SITE, 'reference/pro-index.md');
if (!existsSync(proIndex)) fail('pro', 'reference/pro-index.md was not generated');
else for (const r of proRoutes) if (!text(proIndex).includes(r)) fail('pro', `${r} is missing from the Pro features index`);

// --- snippets ---------------------------------------------------------------------------------------------------------------
const cfg = S.snippets();
const groups = new Set(cfg.groups);
for (const l of cfg.languages) {
  if (!S.exists(l.file)) {
    fail('snippets', `${l.file} does not exist`);
    continue;
  }
  for (const g of cfg.groups) {
    const { file, whole } = S.snippetSource(cfg, l, g);
    if (!S.exists(file)) {
      fail('snippets', `${file} (docs/snippets.yml sources, ${g}) does not exist`);
      continue;
    }
    const missing = cfg.missing?.[l.id]?.[g];
    if (whole) {
      // The sample is the whole file: nothing to find in it, and a reason for its absence would contradict it.
      if (missing) fail('snippets', `${file} is the ${g} sample of ${l.id}, but docs/snippets.yml says it is missing`);
      continue;
    }
    const found = S.regions(file);
    if (!missing && !found[g]) fail('snippets', `${file} has no region ${g}`);
    if (missing && found[g]) fail('snippets', `${file} has region ${g}, but docs/snippets.yml says it is missing`);
  }
}
for (const [g, langs] of Object.entries(cfg.sources || {})) {
  if (!groups.has(g)) fail('snippets', `docs/snippets.yml sources names ${g}, which is no group`);
  for (const id of Object.keys(langs)) if (!cfg.languages.some((l) => l.id === id)) fail('snippets', `docs/snippets.yml sources: no language ${id}`);
}
for (const p of handWritten) {
  for (const m of text(p).matchAll(/<!--@include: [./]*snippets\/([\w-]+)\.md-->/g)) {
    if (!groups.has(m[1])) fail('snippets', `${relative(S.SITE, p)} includes snippets/${m[1]}.md, which is no group of docs/snippets.yml`);
  }
  if (/^<<< /m.test(text(p))) fail('snippets', `${relative(S.SITE, p)} imports code directly: add a group to docs/snippets.yml instead`);
}

// --- drift ------------------------------------------------------------------------------------------------------------------
const data = S.referenceData();
const documentedEnv = [S.read('deploy/selfhosted.env.example'), S.read('.env.example'), S.read('README.md')].join('\n');
const extra = new Set((data.config_extra || []).map((e) => e.name));
const exempt = new Set(data.config_not_self_hosted || []);
for (const name of S.envNamesInSource()) {
  if (extra.has(name) || exempt.has(name)) continue;
  if (!new RegExp(`\\b${name}\\b`).test(documentedEnv)) fail('drift', `${name} is read in src/ but documented nowhere (deploy/selfhosted.env.example, or docs/reference-data.yml)`);
}
for (const e of data.config_extra || []) {
  if (!S.exists(e.file) || !S.read(e.file).includes(e.name.replace(/_FILE$/, ''))) fail('drift', `config_extra ${e.name}: not read in ${e.file}`);
}
const { tasks, dispatched } = S.cliTasks();
const usage = tasks.map((t) => t.usage.split(' ')[0]);
for (const t of dispatched) if (!usage.includes(t)) fail('drift', `CLI task ${t} is dispatched but not in the USAGE text`);
for (const t of usage) if (!dispatched.includes(t)) fail('drift', `CLI task ${t} is in USAGE but not dispatched`);
for (const c of data.commands || []) if (!S.exists(c.file) || !S.read(c.file).includes(c.match)) fail('drift', `command "${c.command}": "${c.match}" not found in ${c.file}`);
const sourceText = S.walk(join(S.ROOT, 'src'), (p) => p.endsWith('.cr')).map((p) => readFileSync(p, 'utf8')).join('\n');
const framework = new Set(['bad_request', 'internal_error', 'method_not_allowed', 'forbidden', 'not_found']); // Azu's own codes
// A retired code stays in the contract, marked as no longer sent, for readers whose server is older: src/ must not have it.
const retired = new Set(data.errors_retired || []);
const documentedCodes = S.errorCodes();
for (const c of documentedCodes) {
  const inSource = sourceText.includes(`"${c.code}"`);
  if (retired.has(c.code)) {
    if (inSource) fail('drift', `error code ${c.code} is listed as retired (docs/reference-data.yml errors_retired) but is in src/`);
    continue;
  }
  if (!inSource && !framework.has(c.code)) fail('drift', `error code ${c.code} (${c.source}) is not in src/`);
}
for (const code of retired) {
  if (!documentedCodes.some((c) => c.code === code)) fail('drift', `errors_retired names ${code}, which no source of the error codes lists any more: remove the entry`);
}
for (const o of S.operations().ops.filter((x) => x.path.startsWith('/api/v1/sdk/'))) {
  const short = o.colon.replace('/api/v1', '');
  const generic = short.replace(/:\w+/g, ':_');
  const mentioned = allText.includes(short) || allText.replace(/:\w+/g, ':_').includes(generic);
  if (!mentioned) fail('drift', `SDK gateway route ${o.method} ${o.colon} is mentioned on no hand-written page`);
}
// The Python SDK is the reference: every public method of its client and handler context is named on a page or exempted.
const python = S.read('templates/sdks/python/joobq/__init__.py.j2');
const transport = new Set(data.sdk_methods_transport || []);
for (const cls of ['JoobQClient', 'ExecutionContext', 'JoobQWorker']) {
  const body = python.split(`\nclass ${cls}`)[1]?.split('\nclass ')[0] || '';
  for (const m of body.matchAll(/^ {4}def ([a-z][a-z_]*)\(/gm)) {
    if (transport.has(m[1])) continue;
    if (!new RegExp(`\\b${m[1]}\\b`).test(allText)) fail('drift', `Python SDK ${cls}.${m[1]} is mentioned on no page (or list it in docs/reference-data.yml sdk_methods_transport)`);
  }
}

// --- links ------------------------------------------------------------------------------------------------------------------
const slug = (s) => s.replace(/<[^>]+>/g, '').replace(/`/g, '').trim().normalize('NFKD').replace(/[̀-ͯ]/g, '')
  .replace(/[\s~`!@#$%^&*()\-_+=[\]{}|\\;:"'“”‘’<>,.?/]+/g, '-').replace(/-{2,}/g, '-').replace(/^-+|-+$/g, '')
  .replace(/^(\d)/, '_$1').toLowerCase();
function anchors(file) {
  const out = new Set();
  for (const line of text(file).split('\n')) {
    const h = line.match(/^#{1,6} (.*)$/);
    if (!h) continue;
    const custom = h[1].match(/\{#([\w-]+)\}\s*$/);
    out.add(custom ? custom[1] : slug(h[1]));
  }
  return out;
}
const target = (from, link) => {
  const [path] = link.split('#');
  let file = path.startsWith('/') ? join(S.SITE, path) : resolve(dirname(from), path);
  if (!path) file = from;
  const candidates = [file, `${file}.md`, join(file, 'index.md'), file.replace(/\.html$/, '.md')];
  return candidates.find((c) => existsSync(c) && c.endsWith('.md'));
};
for (const p of pages) {
  const body = text(p).replace(/```[\s\S]*?```/g, '');
  for (const m of body.matchAll(/\]\(([^)\s]+)\)|href="([^"]+)"/g)) {
    const link = m[1] || m[2];
    if (/^https:\/\/github\.com\/azutoolkit\/joobqui\/blob\/master\//.test(link)) {
      const path = link.replace(/^https:\/\/github\.com\/azutoolkit\/joobqui\/blob\/master\//, '').split('#')[0];
      if (!S.exists(path)) fail('links', `${relative(S.SITE, p)}: ${link} names a file that is not in the repository`);
      continue;
    }
    if (/^(https?:|mailto:)/.test(link)) continue;
    const file = target(p, link);
    if (!file) {
      fail('links', `${relative(S.SITE, p)}: ${link} does not resolve`);
      continue;
    }
    const hash = link.split('#')[1];
    if (hash && !anchors(file).has(hash)) fail('links', `${relative(S.SITE, p)}: ${link}: no heading #${hash} in ${relative(S.SITE, file)}`);
  }
}

// --- images -----------------------------------------------------------------------------------------------------------------
const shots = join(S.SITE, 'public', 'screenshots');
const shown = new Set();
for (const p of handWritten) {
  const where = relative(S.SITE, p);
  for (const m of text(p).matchAll(/<Screenshot\b([^>]*)\/>/g)) {
    const name = /\bname="([^"]+)"/.exec(m[1])?.[1];
    const alt = /\balt="([^"]*)"/.exec(m[1])?.[1];
    if (!name) {
      fail('images', `${where}: a <Screenshot> without a name`);
      continue;
    }
    if (!alt?.trim()) fail('images', `${where}: <Screenshot name="${name}"> has no alt text`);
    for (const theme of ['light', 'dark']) {
      const file = `${name}-${theme}.webp`;
      shown.add(file);
      if (!existsSync(join(shots, file))) fail('images', `${where}: public/screenshots/${file} does not exist (node docs/scripts/screenshots.mjs)`);
    }
  }
  for (const m of text(p).matchAll(/!\[([^\]]*)\]\(([^)\s]+)[^)]*\)/g)) {
    if (!m[1].trim()) fail('images', `${where}: the image ${m[2]} has no alt text`);
    if (/^https?:/.test(m[2])) continue;
    const file = m[2].startsWith('/') ? join(S.SITE, 'public', m[2]) : resolve(dirname(p), m[2]);
    if (!existsSync(file)) fail('images', `${where}: the image ${m[2]} does not exist`);
  }
}
if (existsSync(shots)) {
  for (const file of readdirSync(shots)) if (!shown.has(file)) fail('images', `public/screenshots/${file} is shown by no page: remove it or use it`);
}

if (failures.length) {
  console.error(failures.join('\n'));
  console.error(`\ndocs check: ${failures.length} failure(s)`);
  process.exit(1);
}
console.log(`docs check: ${S.features().length} features, ${cfg.groups.length} snippet groups, ${proRoutes.size} Pro gateway routes, ${handWritten.length} pages: all gates pass`);
