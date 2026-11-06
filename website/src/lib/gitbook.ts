// Turns a catalog page (GitBook-flavoured Markdown) into the Markdown + HTML Astro renders.
//
// The console parses the same syntax into blocks (frontend/utils/documentation.ts, parseMarkdownBlocks); the
// website keeps Astro's Markdown pipeline (GFM, Shiki, heading ids, the base-path link rewrite) and only
// rewrites what GitBook adds, into HTML wrappers separated from their Markdown body by blank lines so the body
// is still parsed as Markdown:
//
//   {% hint style="info" %} ... {% endhint %}       -> <div class="doc-hint doc-hint-info" role="note">
//   {% tabs %} {% tab title="X" %} ... {% endtabs %} -> [data-tabs] group (BaseLayout's tab script drives it)
//   {% stepper %} {% step %} ... {% endstepper %}    -> <ol class="doc-stepper"><li class="doc-step">
//   {% code title="f" lineNumbers="true" %}          -> a .doc-code-title caption before the fenced block
//   <table data-view="cards">                        -> .doc-cards links (the console's parseCardsTable)
//   <details><summary>                               -> kept, with blank lines so the body is Markdown
//   ```mermaid                                       -> <pre data-mermaid> (rendered in the browser)
//
// Links between pages are resolved with the console's resolver (see linkTarget in ./catalog.ts); links to pages
// the website leaves out become plain text, and a table row or list item whose only links are such is dropped.
import { parseCardsTable } from '../generated/documentation';
import { linkTarget, plainTitle, type LinkTarget } from './catalog';

/** Where a link of a page goes: the catalog's resolver, or the JoobQ book's (src/lib/core-docs.ts). */
export type LinkResolver = (href: string, file: string) => LinkTarget;

const escapeHtml = (text: string) =>
  text.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);

const attr = (tag: string, name: string) => tag.match(new RegExp(`${name}=["']([^"']*)["']`))?.[1];

const HINT_STYLES = new Set(['info', 'success', 'warning', 'danger']);
const HINT_LABELS: Record<string, string> = { info: 'Note', success: 'Tip', warning: 'Warning', danger: 'Danger' };

const MD_LINK = /\[([^\]]*)\]\(([^)\s]+)\)/g;
const HTML_LINK = /<a\s+href=["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>/g;

/** Rewrites the links of one line. `null` means: drop the line (every link in it went to a left-out page). */
function rewriteLinks(line: string, file: string, resolve: LinkResolver): string | null {
  let links = 0;
  let dropped = 0;
  const md = line.replace(MD_LINK, (whole, text: string, href: string) => {
    const target = resolve(href, file);
    links++;
    if (target.kind === 'page') return `[${text}](${target.href})`;
    if (target.kind === 'excluded') {
      dropped++;
      return text;
    }
    return target.kind === 'keep' ? whole : text;
  });
  const html = md.replace(HTML_LINK, (whole, href: string, text: string) => {
    const target = resolve(href, file);
    links++;
    if (target.kind === 'page') return whole.replace(href, target.href);
    if (target.kind === 'excluded') {
      dropped++;
      return text;
    }
    return target.kind === 'keep' ? whole : text;
  });
  const row = /^\s*(\||[-*]\s|\d+\.\s)/.test(line);
  return row && links > 0 && dropped === links ? null : html;
}

function cardsHtml(tableHtml: string, file: string, resolve: LinkResolver): string {
  const cards = parseCardsTable(tableHtml, file).flatMap((card) => {
    const target = card.href ? resolve(card.href, file) : { kind: 'unknown' as const };
    if (target.kind === 'excluded') return [];
    const href = target.kind === 'page' ? target.href : target.kind === 'keep' ? card.href : null;
    const inner =
      `<span class="doc-card-title">${escapeHtml(card.title)}</span>` +
      (card.badge ? `<span class="doc-card-badge">${escapeHtml(card.badge)}</span>` : '') +
      (card.body ? `<span class="doc-card-body">${escapeHtml(card.body)}</span>` : '');
    return [href ? `<a class="doc-card" href="${escapeHtml(href)}">${inner}</a>` : `<div class="doc-card">${inner}</div>`];
  });
  return `<div class="doc-cards">${cards.join('')}</div>`;
}

interface Context {
  file: string;
  resolve: LinkResolver;
  /** Numbers tab groups so their ids are unique on the page. */
  tabGroups: number;
  /** Stack of open tab groups: the index of the next tab in each. */
  tabs: { group: number; next: number }[];
}

/** The titles of the tabs of the `{% tabs %}` opened on `lines[start]`, at its own nesting level. */
function tabTitles(lines: string[], start: number): string[] {
  const titles: string[] = [];
  let depth = 0;
  for (let i = start; i < lines.length; i++) {
    const t = lines[i]!.trim();
    if (t.startsWith('{% tabs')) depth++;
    else if (t.startsWith('{% endtabs')) {
      depth--;
      if (depth === 0) break;
    } else if (depth === 1 && /^\{% tab\s/.test(t)) titles.push(plainTitle(attr(t, 'title') ?? `Tab ${titles.length + 1}`));
  }
  return titles;
}

/** GitBook Markdown -> Markdown with HTML wrappers. `file` is the entry's path in the catalog (for links). */
export function gitbookToMarkdown(markdown: string, file: string, resolve: LinkResolver = linkTarget): string {
  const lines = markdown.replace(/\r\n/g, '\n').split('\n');
  const out: string[] = [];
  const ctx: Context = { file, resolve, tabGroups: 0, tabs: [] };
  let code: { title?: string; lineNumbers: boolean } | null = null;
  let i = 0;

  // The page title is the layout's <h1> (the book puts a <!-- diataxis: ... --> note above some titles).
  while (i < lines.length && (lines[i]!.trim() === '' || /^<!--.*-->$/.test(lines[i]!.trim()))) i++;
  if (/^#\s+/.test(lines[i] ?? '')) i++;

  const emit = (...chunk: string[]) => out.push(...chunk);

  for (; i < lines.length; i++) {
    const line = lines[i]!;
    const t = line.trim();
    const indent = line.slice(0, line.length - line.trimStart().length);

    // Fenced code: copied untouched (mermaid becomes a diagram placeholder).
    const fence = t.match(/^(`{3,}|~{3,})\s*([\w+-]*)/);
    if (fence) {
      const marker = fence[1]!;
      const lang = fence[2] ?? '';
      const body: string[] = [];
      i++;
      while (i < lines.length && !lines[i]!.trim().startsWith(marker)) body.push(lines[i++]!);
      if (lang === 'mermaid') {
        const source = body.map((l) => l.slice(Math.min(indent.length, l.length - l.trimStart().length))).join('\n');
        const caption = code?.title ? `<figcaption class="doc-code-title">${escapeHtml(code.title)}</figcaption>` : '';
        // <pre> starts an HTML block that only </pre> ends, so blank lines in the source stay inside it.
        emit('', `${indent}<figure class="doc-mermaid">${caption}`, '', `<pre class="mermaid-source" data-mermaid>${escapeHtml(source)}</pre>`, '', `${indent}</figure>`, '');
      } else {
        if (code) {
          const numbers = code.lineNumbers ? ' data-line-numbers' : '';
          emit('', `${indent}<div class="doc-code-title"${numbers}>${escapeHtml(code.title ?? '')}</div>`, '');
        }
        emit(line, ...body, `${indent}${marker}`);
      }
      code = null;
      continue;
    }

    if (t.startsWith('{% code')) {
      code = { title: attr(t, 'title'), lineNumbers: attr(t, 'lineNumbers') === 'true' };
      continue;
    }
    if (t.startsWith('{% endcode')) continue;

    if (t.startsWith('{% hint')) {
      const style = attr(t, 'style') ?? 'info';
      const tone = HINT_STYLES.has(style) ? style : 'info';
      emit('', `${indent}<div class="doc-hint doc-hint-${tone}" role="note" aria-label="${HINT_LABELS[tone]}">`, '');
      continue;
    }
    if (t.startsWith('{% endhint')) {
      emit('', `${indent}</div>`, '');
      continue;
    }

    if (t.startsWith('{% tabs')) {
      const group = ++ctx.tabGroups;
      ctx.tabs.push({ group, next: 0 });
      const buttons = tabTitles(lines, i)
        .map(
          (title, n) =>
            `<button type="button" role="tab" id="doc-tabs-${group}-tab-${n}" aria-controls="doc-tabs-${group}-panel-${n}" aria-selected="${n === 0}" tabindex="${n === 0 ? 0 : -1}">${escapeHtml(title)}</button>`,
        )
        .join('');
      emit('', `<div class="doc-tabs" data-tabs><div role="tablist" class="doc-tablist" aria-label="Choose a variant">${buttons}</div>`, '');
      continue;
    }
    if (/^\{% tab\s/.test(t)) {
      const open = ctx.tabs[ctx.tabs.length - 1];
      if (!open) continue;
      const n = open.next++;
      const id = `doc-tabs-${open.group}`;
      emit('', `<div role="tabpanel" class="doc-tabpanel" id="${id}-panel-${n}" aria-labelledby="${id}-tab-${n}" tabindex="0"${n === 0 ? '' : ' hidden'}>`, '');
      continue;
    }
    if (t.startsWith('{% endtabs')) {
      ctx.tabs.pop();
      emit('', '</div>', '');
      continue;
    }
    if (t.startsWith('{% endtab')) {
      emit('', '</div>', '');
      continue;
    }

    if (t.startsWith('{% stepper')) {
      emit('', '<ol class="doc-stepper">', '');
      continue;
    }
    if (t.startsWith('{% endstepper')) {
      emit('', '</ol>', '');
      continue;
    }
    if (t.startsWith('{% step')) {
      emit('', '<li class="doc-step">', '');
      continue;
    }
    if (t.startsWith('{% endstep')) {
      emit('', '</li>', '');
      continue;
    }

    if (t.startsWith('<table') && t.includes('data-view="cards"')) {
      const table = [line];
      while (i + 1 < lines.length && !lines[i]!.includes('</table>')) table.push(lines[++i]!);
      emit('', cardsHtml(table.join('\n'), file, resolve), '');
      continue;
    }

    if (t.startsWith('<details')) {
      emit('', line);
      continue;
    }
    if (t.startsWith('<summary')) {
      emit(line, '');
      continue;
    }
    if (t.startsWith('</details')) {
      emit('', line, '');
      continue;
    }

    const rewritten = rewriteLinks(line, file, resolve);
    if (rewritten !== null) emit(rewritten);
  }

  return out.join('\n');
}
