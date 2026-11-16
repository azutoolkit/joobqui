/* Break-even simulator charts: pure functions that return SVG markup strings. */
(function () {
  const W = 640, H = 240;

  const esc = (text) => String(text)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");

  const usd = (value) => (value < 0 ? "-" : "") + "$" + Math.abs(value).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  const svg = (body, height = H) => `<svg viewBox="0 0 ${W} ${height}" role="img">${body}</svg>`;

  const ROW = 52; // one waterfall step per row: label and amount on a line, the bar under them

  /** Floating bars for steps [{ label, value }], one row each: first is the total, last the result, the ones between are deductions. */
  function waterfall(steps) {
    const max = steps.length && steps[0].value > 0 ? steps[0].value : 1;
    const x = (value) => 8 + (value / max) * (W - 16);
    let level = max;
    const parts = steps.map((step, index) => {
      const isTotal = index === 0 || index === steps.length - 1;
      const high = isTotal ? step.value : level;
      const low = isTotal ? 0 : level + step.value;
      if (!isTotal) level = low;
      const left = Math.min(x(high), x(low));
      const width = Math.abs(x(high) - x(low));
      const top = index * ROW + 8;
      const classes = "bar" + (isTotal ? " total" : "") + (step.value < 0 ? " neg" : "");
      return `<text class="label" x="8" y="${top + 18}">${esc(step.label)}</text>` +
        `<text class="value" x="${W - 8}" y="${top + 18}" text-anchor="end">${usd(step.value)}</text>` +
        `<rect class="${classes}" x="${left.toFixed(1)}" y="${top + 26}" width="${width.toFixed(1)}" height="16"><title>${esc(step.label)}: ${usd(step.value)}</title></rect>`;
    });
    return svg(parts.join(""), Math.max(steps.length, 1) * ROW + 8);
  }

  /** Two lines over the projection rows, MRR and cumulative cash, each scaled to its own maximum, with zero cash marked. */
  function trajectory(rows) {
    const maxMrr = Math.max(1, ...rows.map((row) => row.mrr));
    const maxCash = Math.max(1, ...rows.map((row) => Math.abs(row.cumulativeCash)));
    const x = (index) => 10 + (index / Math.max(rows.length - 1, 1)) * (W - 20);
    const line = (cls, yOf) => `<polyline class="${cls}" fill="none" points="${rows.map((row, index) => x(index).toFixed(1) + "," + yOf(row).toFixed(1)).join(" ")}"/>`;
    const mrrY = (row) => 230 - (row.mrr / maxMrr) * 190;
    const cashY = (row) => 135 - (row.cumulativeCash / maxCash) * 95;
    const zero = `<line class="zero" x1="10" x2="${W - 10}" y1="135" y2="135"/>`;
    const legend = `<text class="legend mrr" x="10" y="20">MRR (own scale)</text><text class="legend cash" x="${W - 10}" y="20" text-anchor="end">Cumulative cash (own scale)</text>`;
    if (!rows.length) return svg(zero + legend);
    const last = rows[rows.length - 1];
    // Labels sit above their line's end; when the two ends are close, cash goes below its line instead.
    // Labels sit above their line's end, kept inside the chart; when they would touch, the lower one moves down a line.
    const fit = (y) => Math.min(H - 34, Math.max(50, y - 8));
    let mrrEnd = fit(mrrY(last)), cashEnd = fit(cashY(last));
    if (Math.abs(mrrEnd - cashEnd) < 30) {
      if (cashY(last) >= mrrY(last)) cashEnd = mrrEnd + 30; else mrrEnd = cashEnd + 30;
    }
    const end = (cls, y, value) => `<text class="end ${cls}" x="${W - 10}" y="${y.toFixed(1)}" text-anchor="end">${usd(value)}</text>`;
    return svg(
      zero + line("mrr", mrrY) + line("cash", cashY) + legend +
      end("mrr", mrrEnd, last.mrr) + end("cash", cashEnd, last.cumulativeCash)
    );
  }

  const LIMIT_HOURS = 1; // the playbook budgets one hour a week for support

  /** One bar per { logos, hours }, with a dashed line at the weekly support hours one person can spare. */
  function supportBars(points) {
    const max = Math.max(LIMIT_HOURS, ...points.map((point) => point.hours));
    const y = (hours) => 200 - (hours / max) * 170;
    const slot = W / Math.max(points.length, 1);
    const bars = points.map((point, index) => {
      const x = index * slot + slot * 0.15;
      return `<rect class="bar" x="${x.toFixed(1)}" y="${y(point.hours).toFixed(1)}" width="${(slot * 0.7).toFixed(1)}" height="${(200 - y(point.hours)).toFixed(1)}"><title>${esc(point.logos)} logos: ${point.hours.toFixed(2)} h/week</title></rect>` +
        `<text class="label" x="${(x + slot * 0.35).toFixed(1)}" y="224" text-anchor="middle">${esc(point.logos)} logos</text>`;
    });
    const limit = `<line class="limit" x1="0" x2="${W}" y1="${y(LIMIT_HOURS).toFixed(1)}" y2="${y(LIMIT_HOURS).toFixed(1)}" stroke-dasharray="4 4"/>` +
      `<text class="legend" x="4" y="${(y(LIMIT_HOURS) - 6).toFixed(1)}">${LIMIT_HOURS} h/week</text>`;
    return svg(bars.join("") + limit);
  }

  const api = { waterfall, trajectory, supportBars };
  if (typeof module !== "undefined") module.exports = api; else globalThis.Charts = api;
})();
