(function () {
  "use strict";
  const state = {
    inputs: Object.assign({}, Simulator.DEFAULTS),
    mode: "pretax",
    entity: "llc",
    salaryShare: 0.4,
  };
  const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });

  const SLIDERS = [
    { key: "monthlyPrice", kind: "money" },
    { key: "annualShare", kind: "percent" },
    { key: "visitors", kind: "count" },
    { key: "visitorToOss", kind: "percent" },
    { key: "ossToPro", kind: "percent" },
    { key: "churn", kind: "percent" },
    { key: "fixedOpex", kind: "money" },
    { key: "reservePct", kind: "percent" },
  ];
  const FORMAT = {
    money: (v) => "$" + v.toLocaleString("en-US"),
    percent: (v) => Number(v.toFixed(1)) + "%",
    count: (v) => v.toLocaleString("en-US"),
  };

  const STORAGE_KEY = "joobq-breakeven-v1";
  const BASELINE = JSON.stringify(state);
  const salarySlider = document.getElementById("salaryShare");

  // The model keeps percentages as fractions; the sliders show them out of 100.
  function scale(kind) {
    return kind === "percent" ? 100 : 1;
  }

  function isNumber(value) {
    return typeof value === "number" && Number.isFinite(value);
  }

  function clamp(value, min, max) {
    return Math.min(max, Math.max(min, value));
  }

  function decimalsOf(step) {
    return (step.split(".")[1] || "").length;
  }

  // Snapping to the step keeps the model on the value the slider can show;
  // rounding to the step's decimals drops floating-point noise such as 2.0000000000000004.
  function snap(value, slider) {
    const min = Number(slider.min);
    const step = Number(slider.step);
    const snapped = min + Math.round((value - min) / step) * step;
    return Number(snapped.toFixed(decimalsOf(slider.step)));
  }

  function fitToSlider(slider, value) {
    return snap(clamp(value, Number(slider.min), Number(slider.max)), slider);
  }

  function setKpi(key, text) {
    document.querySelector(`[data-kpi="${key}"] strong`).textContent = text;
  }

  function asObject(value) {
    return value && typeof value === "object" ? value : {};
  }

  function sanitizeInputs(stored, defaults) {
    SLIDERS.forEach(({ key, kind }) => {
      const value = stored[key];
      if (!isNumber(value)) return;
      const slider = document.getElementById(key);
      defaults[key] = fitToSlider(slider, value * scale(kind)) / scale(kind);
    });
  }

  function sanitizeSalaryShare(value, fallback) {
    if (!isNumber(value)) return fallback;
    return fitToSlider(salarySlider, value * 100) / 100;
  }

  function sanitize(raw) {
    const stored = asObject(raw);
    const result = JSON.parse(BASELINE);
    sanitizeInputs(asObject(stored.inputs), result.inputs);
    if (stored.mode === "pretax" || stored.mode === "aftertax") result.mode = stored.mode;
    if (stored.entity === "llc" || stored.entity === "scorp") result.entity = stored.entity;
    result.salaryShare = sanitizeSalaryShare(stored.salaryShare, result.salaryShare);
    return result;
  }

  // Storage can be unavailable (private mode, blocked site data): the page still works without it.
  function save() {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
    } catch (e) {}
  }

  function load() {
    try {
      return sanitize(JSON.parse(localStorage.getItem(STORAGE_KEY)));
    } catch (e) {
      return sanitize(null);
    }
  }

  function syncSliders() {
    SLIDERS.forEach(({ key, kind }) => {
      const input = document.getElementById(key);
      input.value = state.inputs[key] * scale(kind);
      document.querySelector(`output[for="${key}"]`).textContent = FORMAT[kind](Number(input.value));
    });
  }

  function syncTaxControls() {
    document.querySelector(`input[name=mode][value="${state.mode}"]`).checked = true;
    document.getElementById("entity").value = state.entity;
    salarySlider.value = state.salaryShare * 100;
    document.querySelector("output[for=salaryShare]").textContent = Number(salarySlider.value) + "%";
    document.getElementById("modeB").hidden = state.mode !== "aftertax";
    salarySlider.closest(".slider").hidden = state.entity !== "scorp";
  }

  function sync() {
    syncSliders();
    syncTaxControls();
  }

  function update() {
    sync();
    render();
    save();
  }

  function fill(id, svg, summary) {
    const holder = document.getElementById(id);
    holder.innerHTML = svg + '<p class="summary"></p>';
    holder.querySelector("svg").setAttribute("aria-label", summary);
    holder.querySelector("p.summary").textContent = summary;
  }

  function renderWaterfall(i, u, logos, after, draw, takeHome) {
    if (!Number.isFinite(logos)) {
      fill("waterfall", Charts.waterfall([]), "The target is not reachable with these assumptions.");
      return;
    }
    const gross = Simulator.mrr(logos, i);
    const owner = after ? takeHome(draw) : draw;
    const steps = [
      { label: "Gross MRR", value: gross },
      { label: "Payment fees", value: -logos * u.blendedFee },
      { label: "Fixed opex", value: -i.fixedOpex },
      { label: "Cash reserve", value: -(logos * u.net - i.fixedOpex) * i.reservePct },
    ];
    if (after) steps.push({ label: "Taxes", value: -(draw - owner) });
    steps.push({ label: "Owner pay", value: owner });
    const summary = `Of ${money.format(gross)} monthly revenue at ${logos} logos, ${money.format(owner)} reaches the owner.`;
    fill("waterfall", Charts.waterfall(steps), summary);
  }

  function renderTrajectory(i) {
    const rows = Simulator.projection(i).rows;
    const last = rows[rows.length - 1];
    const summary = `Month ${last.month}: ${Math.round(last.logos)} logos, ${money.format(last.mrr)} MRR, ${money.format(last.cumulativeCash)} cumulative cash.`;
    fill("trajectory", Charts.trajectory(rows), summary);
  }

  const MATRIX_PRICES = [149, 199, 249, 299, 399];
  const MATRIX_CHURNS = [0.005, 0.01, 0.015, 0.02, 0.03, 0.05];
  const SUPPORT_SCALE = [150, 300, 500];

  function cell(tag, text, scope) {
    const element = document.createElement(tag);
    element.textContent = text;
    if (scope) element.setAttribute("scope", scope);
    return element;
  }

  function nearestIndex(values, target) {
    return values.reduce((best, value, index) => (Math.abs(value - target) < Math.abs(values[best] - target) ? index : best), 0);
  }

  function matrixRow(churn, cells, currentColumn) {
    const row = document.createElement("tr");
    row.appendChild(cell("th", Number((churn * 100).toFixed(1)) + "%", "row"));
    cells.forEach((months, index) => {
      const td = row.appendChild(cell("td", months === null ? "never" : months + " mo"));
      if (index === currentColumn) {
        td.className = "current";
        td.setAttribute("aria-current", "true");
      }
    });
    return row;
  }

  function renderMatrix(i, takeHome) {
    const matrix = Simulator.sensitivityMatrix(i, MATRIX_PRICES, MATRIX_CHURNS, takeHome);
    const table = document.createElement("table");
    table.appendChild(cell("caption", "Months until recurring income reaches the target (never = not within 10 years)"));
    const head = document.createElement("tr");
    head.appendChild(cell("th", "Churn / price"));
    matrix.prices.forEach((price) => head.appendChild(cell("th", "$" + price, "col")));
    table.appendChild(document.createElement("thead")).appendChild(head);
    const body = table.appendChild(document.createElement("tbody"));
    const column = nearestIndex(matrix.prices, i.monthlyPrice), currentRow = nearestIndex(matrix.churns, i.churn);
    matrix.churns.forEach((churn, index) => body.appendChild(matrixRow(churn, matrix.cells[index], index === currentRow ? column : -1)));
    const scroller = document.createElement("div");
    scroller.className = "table-scroll";
    scroller.appendChild(table);
    document.getElementById("matrix").replaceChildren(scroller);
  }

  function renderSupport(i, logos) {
    if (!Number.isFinite(logos)) {
      fill("support", Charts.supportBars([]), "The target is not reachable with these assumptions.");
      return;
    }
    const counts = [...new Set([logos].concat(SUPPORT_SCALE))].sort((a, b) => a - b);
    const points = counts.map((count) => ({ logos: count, hours: Simulator.supportHoursPerWeek(count, i) }));
    const summary = `At ${logos} logos: ${Simulator.supportHoursPerWeek(logos, i).toFixed(2)} h/week of support (assumes ${i.ticketsPerLogoPerMonth} tickets per logo per month, ${i.minutesPerTicket} minutes each).`;
    fill("support", Charts.supportBars(points), summary);
  }

  function render() {
    const i = state.inputs;
    const u = Simulator.unitEconomics(i);
    const takeHome = (d) => Tax.afterTax(12 * d, { entity: state.entity, salaryShare: state.salaryShare }).net / 12;
    const after = state.mode === "aftertax";
    const logos = Simulator.logosForTarget(i, after ? takeHome : undefined);
    const draw = Simulator.ownerDraw(logos, i);
    setKpi("arpu", money.format(u.arpu));
    setKpi("fee", money.format(u.blendedFee));
    setKpi("net", money.format(u.net));
    setKpi("margin", (u.margin * 100).toFixed(2) + "%");
    setKpi("breakEven", String(Simulator.breakEvenLogos(i)));
    const reachable = Number.isFinite(logos), NOT_REACHABLE = "not reachable";
    setKpi("logos", reachable ? String(logos) : NOT_REACHABLE);
    setKpi("mrr", reachable ? money.format(Simulator.mrr(logos, i)) : NOT_REACHABLE);
    setKpi("draw", reachable ? money.format(after ? takeHome(draw) : draw) : NOT_REACHABLE);
    setKpi("day1", money.format(Simulator.day1Cash(10, i)));
    renderWaterfall(i, u, logos, after, draw, takeHome);
    renderTrajectory(i);
    renderMatrix(i, after ? takeHome : undefined);
    renderSupport(i, logos);
    const drawLabel = after ? "After-tax personal cash / month" : "Owner draw / month";
    document.querySelector('[data-kpi="draw"] span').textContent = drawLabel;
  }

  document.querySelectorAll("input[name=mode]").forEach((radio) => {
    radio.addEventListener("change", () => {
      state.mode = radio.value;
      update();
    });
  });
  document.getElementById("entity").addEventListener("change", (e) => {
    state.entity = e.target.value;
    update();
  });
  salarySlider.addEventListener("input", () => {
    const value = Number(salarySlider.value);
    if (!Number.isFinite(value)) return;
    state.salaryShare = fitToSlider(salarySlider, value) / 100;
    update();
  });
  document.getElementById("reset").addEventListener("click", () => {
    Object.assign(state, JSON.parse(BASELINE));
    update();
  });
  function download(filename, type, text) {
    const url = URL.createObjectURL(new Blob([text], { type }));
    const link = document.createElement("a");
    link.href = url;
    link.download = filename;
    document.body.appendChild(link);
    link.click();
    link.remove();
    // Revoking at once can cancel the download in some browsers: give it a moment to start.
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }
  document.getElementById("export-json").addEventListener("click", () => {
    download("joobq-breakeven.json", "application/json", Exporter.toJson(Exporter.snapshot(state, Simulator, Tax)));
  });
  document.getElementById("export-md").addEventListener("click", () => {
    download("joobq-breakeven.md", "text/markdown", Exporter.toMarkdown(Exporter.snapshot(state, Simulator, Tax)));
  });
  SLIDERS.forEach(({ key, kind }) => {
    const input = document.getElementById(key);
    input.addEventListener("input", () => {
      const value = Number(input.value);
      if (!Number.isFinite(value)) return;
      state.inputs[key] = clamp(value, Number(input.min), Number(input.max)) / scale(kind);
      update();
    });
  });

  Object.assign(state, load());
  update();
})();
