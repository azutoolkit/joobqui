/* Break-even simulator charts: pure functions that return SVG markup strings. */
(function () {
  const W = 640, H = 240;

  const esc = (text) => String(text)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");

  const usd = (value) => (value < 0 ? "-" : "") + "$" + Math.abs(value).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });

  const svg = (body) => `<svg viewBox="0 0 ${W} ${H}" role="img">${body}</svg>`;

  /** Bars for steps [{ label, value }]: first is the total, last the result, the ones between are deductions. */
  function waterfall(steps) {
    const max = steps.length && steps[0].value > 0 ? steps[0].value : 1;
    const slot = W / Math.max(steps.length, 1);
    const y = (value) => 200 - (value / max) * 180;
    let level = max;
    const parts = steps.map((step, index) => {
      const isTotal = index === 0 || index === steps.length - 1;
      const high = isTotal ? step.value : level;
      const low = isTotal ? 0 : level + step.value;
      if (!isTotal) level = low;
      const top = Math.min(y(high), y(low));
      const height = Math.abs(y(high) - y(low));
      const x = index * slot + slot * 0.15;
      const classes = "bar" + (isTotal ? " total" : "") + (step.value < 0 ? " neg" : "");
      return `<rect class="${classes}" x="${x.toFixed(1)}" y="${top.toFixed(1)}" width="${(slot * 0.7).toFixed(1)}" height="${height.toFixed(1)}"><title>${esc(step.label)}: ${usd(step.value)}</title></rect>` +
        `<text class="label" x="${(x + slot * 0.35).toFixed(1)}" y="224" text-anchor="middle">${esc(step.label)}</text>`;
    });
    return svg(parts.join(""));
  }

  /** Two lines over the projection rows, MRR and cumulative cash, each scaled to its own maximum. */
  function trajectory(rows) {
    const maxMrr = Math.max(1, ...rows.map((row) => row.mrr));
    const maxCash = Math.max(1, ...rows.map((row) => Math.abs(row.cumulativeCash)));
    const x = (index) => 10 + (index / Math.max(rows.length - 1, 1)) * (W - 20);
    const line = (cls, yOf) => `<polyline class="${cls}" fill="none" points="${rows.map((row, index) => x(index).toFixed(1) + "," + yOf(row).toFixed(1)).join(" ")}"/>`;
    const mrrY = (row) => 230 - (row.mrr / maxMrr) * 200;
    const cashY = (row) => 130 - (row.cumulativeCash / maxCash) * 100;
    return svg(
      line("mrr", mrrY) + line("cash", cashY) +
      `<text class="legend mrr" x="10" y="14">MRR</text><text class="legend cash" x="70" y="14">Cumulative cash</text>`
    );
  }

  const LIMIT_HOURS = 1; // the playbook budgets one hour a week for support

  /** One bar per { logos, hours }, with a dashed line at the weekly support hours one person can spare. */
  function supportBars(points) {
    const max = Math.max(LIMIT_HOURS, ...points.map((point) => point.hours));
    const y = (hours) => 200 - (hours / max) * 180;
    const slot = W / Math.max(points.length, 1);
    const bars = points.map((point, index) => {
      const x = index * slot + slot * 0.15;
      return `<rect class="bar" x="${x.toFixed(1)}" y="${y(point.hours).toFixed(1)}" width="${(slot * 0.7).toFixed(1)}" height="${(200 - y(point.hours)).toFixed(1)}"><title>${esc(point.logos)} logos: ${point.hours.toFixed(2)} h/week</title></rect>` +
        `<text class="label" x="${(x + slot * 0.35).toFixed(1)}" y="224" text-anchor="middle">${esc(point.logos)} logos</text>`;
    });
    const limit = `<line class="limit" x1="0" x2="${W}" y1="${y(LIMIT_HOURS).toFixed(1)}" y2="${y(LIMIT_HOURS).toFixed(1)}" stroke-dasharray="4 4"/>` +
      `<text class="legend" x="4" y="${(y(LIMIT_HOURS) - 4).toFixed(1)}">${LIMIT_HOURS} h/week</text>`;
    return svg(bars.join("") + limit);
  }

  const api = { waterfall, trajectory, supportBars };
  if (typeof module !== "undefined") module.exports = api; else globalThis.Charts = api;
})();
