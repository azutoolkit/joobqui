// Code samples read at build time from the repository's own tested programs, so the site never shows code written
// for a web page:
// - examples/quickstart/<language>/: the Quickstart's complete first worker (`script/sdk-conformance --first-worker`
//   builds and starts each one against a real server);
// - examples/conformance/<language>/: the conformance workers, cut by their `region NAME` markers, the same regions
//   the documentation site shows (docs/snippets.yml).
// - src/workflows/demo/: the workflows the demo worker runs (`joobqui-selfhosted --demo-worker`), cut by their first
//   line (`block`).
// A missing file, region or block fails the build: a sample cannot silently disappear. (A .mjs file, like the other build
// helpers of src/lib: the site has no Node type definitions.)
import { existsSync, readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';

/** The repository root: the first folder at or above the working directory that holds examples/quickstart. */
function repositoryRoot() {
  let dir = resolve(process.cwd());
  for (let i = 0; i < 6; i++) {
    if (existsSync(join(dir, 'examples', 'quickstart'))) return dir;
    dir = dirname(dir);
  }
  throw new Error('samples: examples/quickstart not found at or above ' + process.cwd());
}
const ROOT = repositoryRoot();

/**
 * The files of docs/snippets.yml (`languages` and `sources.first-worker`). `id` is the language id of
 * src/data/languages.ts, `lang` the highlighter's name, `conformance` the worker whose regions are the samples and
 * `quickstart` the Quickstart's first worker, shown whole (Crystal has none: it runs on the shards, not the gateway).
 * @type {{ id: string, lang: string, conformance: string, quickstart?: string }[]}
 */
export const SOURCES = [
  { id: 'crystal', lang: 'crystal', conformance: 'examples/conformance/crystal/worker.cr' },
  { id: 'python', lang: 'python', conformance: 'examples/conformance/python/worker.py', quickstart: 'examples/quickstart/python/worker.py' },
  { id: 'typescript', lang: 'typescript', conformance: 'examples/conformance/typescript/worker.ts', quickstart: 'examples/quickstart/typescript/worker.ts' },
  { id: 'ruby', lang: 'ruby', conformance: 'examples/conformance/ruby/worker.rb', quickstart: 'examples/quickstart/ruby/worker.rb' },
  { id: 'go', lang: 'go', conformance: 'examples/conformance/go/main.go', quickstart: 'examples/quickstart/go/main.go' },
  { id: 'rust', lang: 'rust', conformance: 'examples/conformance/rust/src/main.rs', quickstart: 'examples/quickstart/rust/src/main.rs' },
  { id: 'java', lang: 'java', conformance: 'examples/conformance/java/Worker.java', quickstart: 'examples/quickstart/java/WelcomeWorker.java' },
  { id: 'php', lang: 'php', conformance: 'examples/conformance/php/worker.php', quickstart: 'examples/quickstart/php/worker.php' },
  { id: 'dotnet', lang: 'csharp', conformance: 'examples/conformance/dotnet/Program.cs', quickstart: 'examples/quickstart/dotnet/Program.cs' },
  { id: 'elixir', lang: 'elixir', conformance: 'examples/conformance/elixir/worker.ex', quickstart: 'examples/quickstart/elixir/worker.exs' },
];

const read = (path) => readFileSync(join(ROOT, path), 'utf8');
const basename = (path) => path.split('/').pop();

/**
 * A whole file, without its trailing newline.
 * @param {string} path @param {string} lang
 * @returns {{ filename: string, lang: string, code: string }}
 */
export function wholeFile(path, lang) {
  return { filename: basename(path), lang, code: read(path).replace(/\s+$/, '') };
}

const MARK = /^\s*(?:#|\/\/)\s*#?\s*(end)?region\s+(\S+)\s*$/;

/**
 * The lines between `region NAME` and `endregion NAME` (every such block of the file, in order), dedented.
 * @param {string} path @param {string} name
 * @returns {string | null} null when the file has no such region
 */
export function regionOf(path, name) {
  const kept = [];
  let inside = false;
  let found = false;
  for (const line of read(path).split('\n')) {
    const mark = line.match(MARK);
    if (mark) {
      if (mark[2] === name) {
        inside = !mark[1];
        found = true;
      }
      continue; // other regions' markers inside this one are not code
    }
    if (inside) kept.push(line);
  }
  if (!found) return null;
  const indents = kept.filter((l) => l.trim()).map((l) => l.length - l.trimStart().length);
  const indent = indents.length ? Math.min(...indents) : 0;
  return kept
    .map((l) => l.slice(indent))
    .join('\n')
    .replace(/^\n+|\s+$/g, '');
}

/**
 * The region as a code file; throws when the file has no such region.
 * @param {string} path @param {string} name @param {string} lang
 * @returns {{ filename: string, lang: string, code: string }}
 */
export function region(path, name, lang) {
  const code = regionOf(path, name);
  if (code === null) throw new Error(`samples: ${path} has no region ${name}`);
  return { filename: `${basename(path)} · ${name}`, lang, code };
}

/**
 * A block of a Ruby-like file (Crystal, Ruby, Elixir): from the line whose text is `opener` to the `end` at the same
 * indentation, dedented. Throws when the file has no such block: the sample follows the program it is cut from.
 * @param {string} path @param {string} opener the block's first line, without its indentation
 * @param {string} lang
 * @returns {{ filename: string, lang: string, code: string }}
 */
export function block(path, opener, lang) {
  const lines = read(path).split('\n');
  const first = lines.findIndex((line) => line.trim() === opener);
  if (first === -1) throw new Error(`samples: ${path} has no line "${opener}"`);
  const indent = lines[first].length - lines[first].trimStart().length;
  const last = lines.findIndex((line, i) => i > first && line === ' '.repeat(indent) + 'end');
  if (last === -1) throw new Error(`samples: the block "${opener}" of ${path} does not end`);
  return { filename: basename(path), lang, code: lines.slice(first, last + 1).map((line) => line.slice(indent)).join('\n') };
}
