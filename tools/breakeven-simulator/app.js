(function () {
  "use strict";
  const state = { inputs: Object.assign({}, Simulator.DEFAULTS), mode: "pretax", entity: "llc", salaryShare: 0.4 };
  const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });
  const set = (key, text) => { document.querySelector(`[data-kpi=${key}] strong`).textContent = text; };

  const SLIDERS = [
    { key: "monthlyPrice", kind: "money" }, { key: "annualShare", kind: "percent" },
    { key: "visitors", kind: "count" }, { key: "visitorToOss", kind: "percent" },
    { key: "ossToPro", kind: "percent" }, { key: "churn", kind: "percent" },
    { key: "fixedOpex", kind: "money" }, { key: "reservePct", kind: "percent" },
  ];
  const FORMAT = {
    money: (v) => "$" + v.toLocaleString("en-US"),
    percent: (v) => Number(v.toFixed(1)) + "%",
    count: (v) => v.toLocaleString("en-US"),
  };

  const KEY = "joobq-breakeven-v1", BASE = JSON.stringify(state);
  const SL = document.getElementById("salaryShare");
  const clamp = (v, lo, hi, d) => (typeof v === "number" && Number.isFinite(v) ? Math.min(hi, Math.max(lo, v)) : d);
  function sanitize(raw) {
    const r = raw && typeof raw === "object" ? raw : {}, d = JSON.parse(BASE), src = r.inputs && typeof r.inputs === "object" ? r.inputs : {};
    SLIDERS.forEach(({ key, kind }) => {
      const el = document.getElementById(key), s = kind === "percent" ? 100 : 1;
      d.inputs[key] = clamp(src[key] * s, Number(el.min), Number(el.max), d.inputs[key] * s) / s;
    });
    if (r.mode === "pretax" || r.mode === "aftertax") d.mode = r.mode;
    if (r.entity === "llc" || r.entity === "scorp") d.entity = r.entity;
    d.salaryShare = clamp(r.salaryShare, 0.2, 1, d.salaryShare);
    return d;
  }
  function save() { try { localStorage.setItem(KEY, JSON.stringify(state)); } catch (e) {} }
  function load() { try { return sanitize(JSON.parse(localStorage.getItem(KEY))); } catch (e) { return sanitize(null); } }
  function sync() {
    SLIDERS.forEach(({ key, kind }) => {
      const input = document.getElementById(key), v = state.inputs[key] * (kind === "percent" ? 100 : 1);
      input.value = v;
      document.querySelector(`output[for=${key}]`).textContent = FORMAT[kind](Number(input.value));
    });
    document.querySelector(`input[name=mode][value=${state.mode}]`).checked = true;
    document.getElementById("entity").value = state.entity;
    SL.value = state.salaryShare * 100;
    document.querySelector("output[for=salaryShare]").textContent = Number(SL.value) + "%";
    document.getElementById("modeB").hidden = state.mode !== "aftertax";
    [SL, document.querySelector("label[for=salaryShare]"), document.querySelector("output[for=salaryShare]")].forEach((e) => { e.hidden = state.entity !== "scorp"; });
  }
  function update() { sync(); render(); save(); }

  function fill(id, svg, summary) {
    const holder = document.getElementById(id);
    holder.innerHTML = svg + '<p class="summary"></p>';
    holder.querySelector("svg").setAttribute("aria-label", summary);
    holder.querySelector("p.summary").textContent = summary;
  }
  function renderCharts(i, u, logos, after, draw, takeHome) {
    if (!Number.isFinite(logos)) {
      fill("waterfall", Charts.waterfall([]), "The target is not reachable with these assumptions.");
    } else {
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
      fill("waterfall", Charts.waterfall(steps), `Of ${money.format(gross)} monthly revenue at ${logos} logos, ${money.format(owner)} reaches the owner.`);
    }
    const rows = Simulator.projection(i).rows, last = rows[rows.length - 1];
    fill("trajectory", Charts.trajectory(rows), `Month ${last.month}: ${Math.round(last.logos)} logos, ${money.format(last.mrr)} MRR, ${money.format(last.cumulativeCash)} cumulative cash.`);
  }

  function render() {
    const i = state.inputs, u = Simulator.unitEconomics(i);
    const takeHome = (d) => Tax.afterTax(12 * d, { entity: state.entity, salaryShare: state.salaryShare }).net / 12;
    const after = state.mode === "aftertax";
    const logos = Simulator.logosForTarget(i, after ? takeHome : undefined);
    const draw = Simulator.ownerDraw(logos, i);
    set("arpu", money.format(u.arpu));
    set("fee", money.format(u.blendedFee));
    set("net", money.format(u.net));
    set("margin", (u.margin * 100).toFixed(2) + "%");
    set("breakEven", String(Simulator.breakEvenLogos(i)));
    set("logos", String(logos));
    set("mrr", money.format(Simulator.mrr(logos, i)));
    set("draw", money.format(after ? takeHome(draw) : draw));
    set("day1", money.format(Simulator.day1Cash(10, i)));
    renderCharts(i, u, logos, after, draw, takeHome);
    document.querySelector("[data-kpi=draw] span").textContent = after ? "After-tax personal cash / month" : "Owner draw / month";
  }

  document.querySelectorAll("input[name=mode]").forEach((r) => r.addEventListener("change", () => { state.mode = r.value; update(); }));
  document.getElementById("entity").addEventListener("change", (e) => { state.entity = e.target.value; update(); });
  SL.addEventListener("input", () => { state.salaryShare = sanitize({ salaryShare: Number(SL.value) / 100 }).salaryShare; update(); });
  document.getElementById("reset").addEventListener("click", () => { Object.assign(state, JSON.parse(BASE)); update(); });
  SLIDERS.forEach(({ key, kind }) => {
    const input = document.getElementById(key);
    input.addEventListener("input", () => {
      const v = Number(input.value);
      if (!Number.isFinite(v)) return;
      state.inputs[key] = Math.min(Number(input.max), Math.max(Number(input.min), v)) / (kind === "percent" ? 100 : 1);
      update();
    });
  });
  Object.assign(state, load());
  update();
})();
