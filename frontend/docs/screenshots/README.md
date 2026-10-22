# Screenshots

Captured from the production build in **mock mode** with Playwright (Chromium). Desktop is 1920×1080, tablet 768×1024, mobile 390×844 at 2×.

| Folder | Contents |
|---|---|
| `desktop/` | overview (dark, light, loading skeleton, collapsed sidebar), queues (incl. optimistic pause), workflow list, graph, timeline, step drawer, history, payloads, time travel, failed run with retries and Re-drive, signal and terminate dialogs, DLQ selection and re-drive, workers, ⌘K search, settings, login |
| `tablet/` | overview, queues, workflow timeline |
| `mobile/` | KPI cards, navigation drawer, queues, workflow list, graph, timeline, execution log (+ payload), step drawer, signal modal, time travel, DLQ selection, purge confirm, workers, ⌘K, light theme |

Regenerate: build (`pnpm build`), start `PORT=3100 node .output/server/index.mjs`, then run the capture script described in the PR review.
