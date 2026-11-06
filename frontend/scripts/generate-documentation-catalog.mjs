// Writes utils/documentationCatalog.ts, the console's documentation catalog (read by components/common/DocumentationPortal.vue
// and by the website), from the Markdown pages in ../docs. Run it after changing a page: `node scripts/generate-documentation-catalog.mjs`.
//
// The pages and their order come from docs/SUMMARY.md: each `* [Label](path)` entry is one page and its label the sidebar
// text (navLabel). A page's title is its H1, its description and icon come from its front matter, and its quadrant from
// its folder (README.md is the overview; pages listed under "## Maintainers" are runbooks). Roles and reading time are
// not written in the pages: they are kept in READERS below (a new page gets its quadrant's default roles and a reading
// time from its word count).
import { existsSync, readFileSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const frontend = join(dirname(fileURLToPath(import.meta.url)), '..');
const docs = join(frontend, '..', 'docs');
const target = join(frontend, 'utils', 'documentationCatalog.ts');

const READERS = {
  "README.md": { roles: ["developer", "operator", "admin", "creator"], minutes: 4 },
  "tutorials/README.md": { roles: ["developer", "operator"], minutes: 3 },
  "tutorials/01-first-10-minutes.md": { roles: ["developer", "operator"], minutes: 10 },
  "tutorials/02-your-first-durable-workflow.md": { roles: ["developer"], minutes: 15 },
  "tutorials/03-schedules-and-alerts.md": { roles: ["developer", "operator"], minutes: 10 },
  "how-to/README.md": { roles: ["developer", "operator", "admin"], minutes: 3 },
  "how-to/connect-your-environment.md": { roles: ["developer", "operator"], minutes: 8 },
  "how-to/operate-workflows-in-production.md": { roles: ["developer", "operator"], minutes: 9 },
  "how-to/zero-downtime-worker-builds.md": { roles: ["developer", "operator"], minutes: 8 },
  "how-to/seal-sensitive-job-payloads.md": { roles: ["developer", "admin"], minutes: 7 },
  "how-to/triage-and-redrive-dead-letters.md": { roles: ["operator"], minutes: 7 },
  "how-to/configure-rbac-sso-and-mfa.md": { roles: ["admin"], minutes: 10 },
  "how-to/deploy-licensed-self-hosted.md": { roles: ["operator", "admin"], minutes: 12 },
  "explanation/README.md": { roles: ["developer", "operator", "admin"], minutes: 3 },
  "explanation/architecture-and-deployment-models.md": { roles: ["developer", "operator", "admin", "creator"], minutes: 9 },
  "explanation/workflow-execution-and-sagas.md": { roles: ["developer", "operator"], minutes: 10 },
  "explanation/security-audit-and-redaction.md": { roles: ["operator", "admin", "creator"], minutes: 9 },
  "explanation/how-workers-run-your-code.md": { roles: ["developer", "operator"], minutes: 7 },
  "reference/README.md": { roles: ["developer", "operator", "admin"], minutes: 3 },
  "reference/worker-sdk.md": { roles: ["developer", "operator"], minutes: 14 },
  "reference/cli-commands.md": { roles: ["developer", "operator", "admin"], minutes: 6 },
  "reference/api-and-webhooks.md": { roles: ["developer", "operator"], minutes: 12 },
  "reference/configuration-and-env-vars.md": { roles: ["developer", "operator", "admin"], minutes: 12 },
  "reference/console-and-rbac-matrix.md": { roles: ["operator", "admin"], minutes: 8 },
  "local-development.md": { roles: ["creator"], minutes: 8 },
  "control-plane-operations.md": { roles: ["creator"], minutes: 15 },
  "tenant-operations.md": { roles: ["creator"], minutes: 12 },
  "operations-services.md": { roles: ["creator", "operator"], minutes: 8 },
  "paid-self-hosted.md": { roles: ["creator"], minutes: 12 }
};
const DEFAULT_ROLES = {
  overview: ['developer', 'operator', 'admin'],
  tutorials: ['developer', 'operator'],
  'how-to': ['developer', 'operator'],
  reference: ['developer', 'operator', 'admin'],
  explanation: ['developer', 'operator'],
  runbooks: ['creator'],
};

/** Every Markdown file under docs/, by basename, to find a page SUMMARY lists by a path it no longer has. */
function filesByName() {
  const found = new Map();
  const walk = (dir) => {
    for (const name of readdirSync(dir)) {
      const path = join(dir, name);
      if (statSync(path).isDirectory()) walk(path);
      else if (name.endsWith('.md')) found.set(name, [...(found.get(name) ?? []), relative(docs, path).split(sep).join('/')]);
    }
  };
  walk(docs);
  return found;
}

function frontMatter(text) {
  const match = text.match(/^---\n([\s\S]*?)\n---\n/);
  if (!match) return { fields: {}, body: text };
  const fields = {};
  const lines = match[1].split('\n');
  for (let i = 0; i < lines.length; i++) {
    const field = lines[i].match(/^(\w+):\s*(.*)$/);
    if (!field) continue;
    let [, key, value] = field;
    if (value === '>-' || value === '>' || value === '|') {
      const block = [];
      while (i + 1 < lines.length && /^\s+\S/.test(lines[i + 1])) block.push(lines[++i].trim());
      value = block.join(' ');
    }
    fields[key] = value.replace(/^['"]|['"]$/g, '');
  }
  return { fields, body: text.slice(match[0].length) };
}

const byName = filesByName();
const entries = [];
let maintainers = false;
for (const line of readFileSync(join(docs, 'SUMMARY.md'), 'utf8').split('\n')) {
  if (line.startsWith('## ')) maintainers = line.slice(3).trim() === 'Maintainers';
  const item = line.match(/^\* \[([^\]]+)\]\(([^)]+)\)/);
  if (!item) continue;
  const [, navLabel, listed] = item;
  let file = listed;
  if (!existsSync(join(docs, file))) {
    const candidates = byName.get(file.split('/').pop()) ?? [];
    if (candidates.length !== 1) throw new Error(`docs catalog: SUMMARY.md lists ${listed}, which is not in docs/`);
    file = candidates[0];
  }
  const { fields, body } = frontMatter(readFileSync(join(docs, file), 'utf8'));
  const title = body.match(/^#\s+(.+)$/m)?.[1]?.trim();
  if (!title) throw new Error(`docs catalog: ${file} has no H1`);
  const quadrant = maintainers ? 'runbooks' : file === 'README.md' ? 'overview' : file.split('/')[0];
  if (!DEFAULT_ROLES[quadrant]) throw new Error(`docs catalog: ${file} is in no quadrant`);
  const base = file.split('/').pop().replace(/\.md$/, '');
  const id = file === 'README.md' ? 'welcome' : quadrant === 'runbooks' ? `runbooks/${base}` : base === 'README' ? `${quadrant}/overview` : file.replace(/\.md$/, '');
  const key = quadrant === 'runbooks' ? listed.split('/').pop() : file;
  const words = body.split(/\s+/).filter(Boolean).length;
  entries.push({
    id,
    navLabel,
    file: quadrant === 'runbooks' ? listed : file,
    title,
    description: fields.description ?? '',
    quadrant,
    roles: READERS[key]?.roles ?? DEFAULT_ROLES[quadrant],
    readTimeMinutes: READERS[key]?.minutes ?? Math.max(3, Math.round(words / 230)),
    icon: fields.icon ?? 'file-lines',
    markdown: body.replace(/^\n+/, '').replace(/\n+$/, ''),
  });
}

const header = `// Auto-generated from /docs — Diátaxis + GitBook documentation catalog for JoobQUI
export type DocQuadrant = 'overview' | 'tutorials' | 'how-to' | 'reference' | 'explanation' | 'runbooks'
export type DocRole = 'developer' | 'operator' | 'admin' | 'creator'

export interface RawDocEntry {
  id: string
  navLabel: string
  file: string
  title: string
  description: string
  quadrant: DocQuadrant
  roles: DocRole[]
  readTimeMinutes: number
  icon: string
  markdown: string
}

`;
writeFileSync(target, `${header}export const DOCUMENTATION_CATALOG: RawDocEntry[] = ${JSON.stringify(entries, null, 2)}\n`);
console.log(`docs catalog: ${entries.length} pages -> ${relative(frontend, target)}`);
