// Client-side helpers of the console replica (#console): the console's success toast (vue-sonner, bottom right, gone
// after 4 s) and its date-time format (frontend/utils/format.ts formatDateTime: "2026-11-08 14:02:11").

const pad = (n: number) => String(n).padStart(2, '0');

export function consoleTime(d: Date): string {
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}

const CHECK =
  '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20Zm4.7 7.7-5.5 5.5a1 1 0 0 1-1.4 0l-2.5-2.5a1 1 0 1 1 1.4-1.4l1.8 1.8 4.8-4.8a1 1 0 0 1 1.4 1.4Z" clip-rule="evenodd"/></svg>';

/** Shows `text` in the toast region of the console replica that contains `from`. */
export function consoleToast(from: Element, text: string): void {
  const region = from.closest('.jq')?.querySelector<HTMLElement>('[data-jq-toasts]');
  if (!region) return;
  const toast = document.createElement('div');
  toast.className = 'jq-toast';
  toast.innerHTML = CHECK;
  const label = document.createElement('span');
  label.textContent = text;
  toast.append(label);
  region.append(toast);
  window.setTimeout(() => toast.remove(), 4000);
}
