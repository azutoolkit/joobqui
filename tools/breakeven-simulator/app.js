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
    document.querySelector("[data-kpi=draw] span").textContent = after ? "After-tax personal cash / month" : "Owner draw / month";
  }

  document.querySelectorAll("input[name=mode]").forEach((r) => r.addEventListener("change", () => {
    state.mode = r.value;
    render();
  }));
  SLIDERS.forEach(({ key, kind }) => {
    const input = document.getElementById(key), output = document.querySelector(`output[for=${key}]`);
    const scale = kind === "percent" ? 100 : 1;
    const show = (v) => { output.textContent = FORMAT[kind](v); };
    input.value = state.inputs[key] * scale;
    show(Number(input.value));
    input.addEventListener("input", () => {
      const v = Number(input.value);
      if (!Number.isFinite(v)) return;
      const clamped = Math.min(Number(input.max), Math.max(Number(input.min), v));
      state.inputs[key] = clamped / scale;
      show(clamped);
      render();
    });
  });
  render();
})();
