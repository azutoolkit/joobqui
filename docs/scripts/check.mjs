// The documentation gates. Run after generate.mjs (npm run check, or script/docs-check from the repository root):
//   features   every docs/features.yml row has a page; a Pro row's page carries <ProNote />; a "coming" row's page says so;
//              every conformance scenario a row names exists, and every scenario is named by a row
//   pro        the SDK gateway routes that raise ProRequired are exactly those docs/reference-data.yml explains, and every
//              console route registered only with a licence is in the OpenAPI document
//   snippets   every group's region exists in every worker that is not marked missing; every include names a group
//   drift      every variable read in src/ is documented; every CLI task and command is documented; every documented
//              error code is in src/; every SDK gateway route and every public method of the reference SDK is mentioned
//   images     every <Screenshot name> has its -light.webp and -dark.webp in site/public/screenshots/ and an alt text; every
//              Markdown image has an alt text and a file that exists; every screenshot file is shown by some page
//   tiers      docs/tiers.yml declares the same plans, limits and features as `Tier` in the licence contracts, the console
//              mock's plan table and the portal's plan cards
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
    fail('features', `${row.id}: ${row.page} is a Pro feature's page but has no <ProNote /> badge`);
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
const gated = new Set(S.gatedGatewayRoutes().map((g) => g.route));
for (const r of gated) if (!notes[r]) fail('pro', `${r} answers 402 pro_required but docs/reference-data.yml (pro_gateway_routes) does not explain when`);
for (const r of Object.keys(notes)) if (!gated.has(r)) fail('pro', `docs/reference-data.yml explains ${r}, which the code no longer gates`);
const golden = S.operations().ops.map((o) => `${o.method} ${o.colon}`.replace(/:\w+/g, ':_'));
for (const r of S.proOnlyConsoleRoutes()) {
  if (!golden.includes(`${r.verb} ${r.path}`.replace(/:\w+/g, ':_'))) fail('pro', `${r.verb} ${r.path} (${r.resource}) is not in spec/golden/openapi.json`);
}
const proIndex = join(S.SITE, 'reference/pro-index.md');
if (!existsSync(proIndex)) fail('pro', 'reference/pro-index.md was not generated');
else for (const r of gated) if (!text(proIndex).includes(r)) fail('pro', `${r} is missing from the Pro features index`);

// --- snippets ---------------------------------------------------------------------------------------------------------------
const cfg = S.snippets();
const groups = new Set(cfg.groups);
for (const l of cfg.languages) {
  if (!S.exists(l.file)) {
    fail('snippets', `${l.file} does not exist`);
    continue;
  }
  for (const g of cfg.groups) {
    const { file } = S.snippetSource(cfg, l, g);
    if (!S.exists(file)) {
      fail('snippets', `${file} (docs/snippets.yml sources, ${g}) does not exist`);
      continue;
    }
    const found = S.regions(file);
    const missing = cfg.missing?.[l.id]?.[g];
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
for (const c of S.errorCodes()) {
  if (!sourceText.includes(`"${c.code}"`) && !framework.has(c.code)) fail('drift', `error code ${c.code} (${c.source}) is not in src/`);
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

// --- tiers ----------------------------------------------------------------------------------------------------------------
const declared = Object.fromEntries(S.tiers().map((t) => [t.id, t]));
const enforced = S.crystalTiers();
for (const id of Object.keys(declared)) if (!enforced[id]) fail('tiers', `docs/tiers.yml declares ${id}, which Tier in contracts.cr does not have`);
for (const id of Object.keys(enforced)) if (!declared[id]) fail('tiers', `Tier ${id} in contracts.cr is not declared in docs/tiers.yml`);
for (const [id, want] of Object.entries(declared)) {
  const code = enforced[id];
  if (!code) continue;
  const same = (field, a, b) => JSON.stringify(a) === JSON.stringify(b) || fail('tiers', `${id}: ${field} is ${JSON.stringify(a)} in docs/tiers.yml and ${JSON.stringify(b)} in contracts.cr`);
  same('max_users', want.max_users, code.max_users);
  same('max_deployments', want.max_deployments, code.max_deployments);
  same('sso', want.sso, code.sso);
  same('features', [...want.features].sort(), [...code.features].sort());
  same('sold', want.sold, code.sold);
}
// The console mock simulates the plans on sale with the numbers the code enforces.
const mock = S.read('frontend/mock/plans.ts');
for (const t of S.tiers().filter((x) => x.sold)) {
  const line = new RegExp(`^\\s+${t.id}: \\{ (.*) \\},?$`, 'm').exec(mock)?.[1];
  if (!line) {
    fail('tiers', `frontend/mock/plans.ts has no plan ${t.id}`);
    continue;
  }
  const users = Number(/max_users: (\d+)/.exec(line)?.[1]);
  const sso = /sso: (true|false)/.exec(line)?.[1] === 'true';
  const features = (/features: \[([^\]]*)\]/.exec(line)?.[1] || '').split(',').map((x) => x.trim().replace(/'/g, '')).filter(Boolean).sort();
  if (users !== t.max_users) fail('tiers', `frontend/mock/plans.ts: ${t.id} max_users is ${users}, docs/tiers.yml says ${t.max_users}`);
  if (sso !== t.sso) fail('tiers', `frontend/mock/plans.ts: ${t.id} sso is ${sso}, docs/tiers.yml says ${t.sso}`);
  if (JSON.stringify(features) !== JSON.stringify([...t.features].sort())) fail('tiers', `frontend/mock/plans.ts: ${t.id} features are [${features}], docs/tiers.yml says [${t.features}]`);
}
// The portal offers the plans on sale, in that order, and no retired one.
const cards = [...S.read('frontend/console/components/LicensingPanel.vue').matchAll(/\{ id: '(\w+)', name:/g)].map((m) => m[1]);
const onSale = S.tiers().filter((t) => t.sold).map((t) => t.id);
if (JSON.stringify(cards) !== JSON.stringify(onSale)) fail('tiers', `the portal's plan cards are [${cards}] and docs/tiers.yml sells [${onSale}]`);
const selfServe = /SELF_SERVE_PLANS = \[([^\]]*)\]/.exec(S.read('frontend/console/utils/plan.ts'))?.[1].split(',').map((x) => x.trim().replace(/'/g, '')).filter(Boolean);
const wanted = S.tiers().filter((t) => t.sold && t.self_serve && t.price !== '$0').map((t) => t.id);
if (JSON.stringify(selfServe) !== JSON.stringify(wanted)) fail('tiers', `the portal's SELF_SERVE_PLANS are [${selfServe}] and docs/tiers.yml says [${wanted}] are bought online`);

if (failures.length) {
  console.error(failures.join('\n'));
  console.error(`\ndocs check: ${failures.length} failure(s)`);
  process.exit(1);
}
console.log(`docs check: ${S.features().length} features, ${cfg.groups.length} snippet groups, ${gated.size} gated gateway routes, ${Object.keys(declared).length} plans, ${handWritten.length} pages: all gates pass`);
