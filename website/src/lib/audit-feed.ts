// Client-side: the audit rows the page's demos append (the simulator's signal and re-drive, the console's re-drive).
// Every <tbody data-audit-feed> on the page gets the row: the console's Audit view ("full") and each simulator's
// inline preview ("compact"). Rows are only ever added, never edited or removed, like the real audit log.

export interface AuditRow {
  actor: string;
  role: 'viewer' | 'operator' | 'admin';
  action: string;
  target: string;
  detail?: string;
  outcome: 'success' | 'failure' | 'denied';
}

const EVENT = 'joobq:audit';

export function appendAudit(row: AuditRow): void {
  window.dispatchEvent(new CustomEvent<AuditRow>(EVENT, { detail: row }));
}

function cell(text: string, className = ''): HTMLTableCellElement {
  const td = document.createElement('td');
  td.textContent = text;
  if (className) td.className = className;
  return td;
}

function pill(text: string, tone: string): HTMLSpanElement {
  const span = document.createElement('span');
  span.className = `pill pill-dot pill-${tone}`;
  span.textContent = text;
  return span;
}

const roleTone = { admin: 'pro', operator: 'accent', viewer: 'neutral' } as const;

function render(row: AuditRow, compact: boolean): HTMLTableRowElement {
  const tr = document.createElement('tr');
  tr.className = 'audit-new';
  const time = new Date().toLocaleTimeString('en-GB', { hour12: false });
  const role = pill(row.role, roleTone[row.role]);
  const outcome = pill(row.outcome, row.outcome === 'success' ? 'ok' : 'err');
  const name = document.createElement('span');
  name.className = 'text-ink';
  name.textContent = row.actor;
  if (compact) {
    // One cell, two lines: who and when, then the action (long paths wrap instead of widening the box).
    const td = document.createElement('td');
    const top = document.createElement('div');
    top.className = 'flex flex-wrap items-center gap-x-2 gap-y-1';
    const t = document.createElement('span');
    t.className = 'font-mono text-faint';
    t.textContent = time;
    outcome.classList.add('ml-auto');
    top.append(t, name, role, outcome);
    const action = document.createElement('div');
    action.className = 'mt-1 font-mono text-ink [overflow-wrap:anywhere]';
    action.textContent = row.action;
    td.append(top, action);
    tr.append(td);
    return tr;
  }
  const who = document.createElement('td');
  who.className = 'whitespace-nowrap';
  name.classList.add('block');
  const line = document.createElement('span');
  line.className = 'mt-1 flex items-center gap-1.5';
  const t = document.createElement('span');
  t.className = 'font-mono text-[0.64rem] text-faint';
  t.textContent = time;
  line.append(t, role);
  who.append(name, line);
  const target = cell(row.detail ? `${row.target} · ${row.detail}` : row.target, 'target font-mono text-muted');
  target.title = target.textContent ?? '';
  const out = document.createElement('td');
  out.append(outcome);
  tr.append(who, cell(row.action, 'font-mono text-ink'), target, out);
  return tr;
}

let listening = false;
export function listenForAudit(): void {
  if (listening) return;
  listening = true;
  window.addEventListener(EVENT, (event) => {
    const row = (event as CustomEvent<AuditRow>).detail;
    document.querySelectorAll<HTMLElement>('[data-audit-feed]').forEach((tbody) => {
      tbody.querySelector('[data-audit-empty]')?.remove();
      tbody.prepend(render(row, tbody.dataset.auditFeed === 'compact'));
    });
  });
}
