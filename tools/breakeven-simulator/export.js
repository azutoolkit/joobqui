/* Break-even simulator export: pure functions, no DOM. */
(function () {
  /** Plain snapshot of the page state and its headline results (USD rounded to cents; null when not reachable). */
  function snapshot(state, Sim, Tax) {
    const i = Object.assign({}, Sim.DEFAULTS, state.inputs);
    const after = state.mode === "aftertax";
    const takeHomeOf = (d) => Tax.afterTax(12 * d, { entity: state.entity, salaryShare: state.salaryShare }).net / 12;
    const u = Sim.unitEconomics(i);
    const logos = Sim.logosForTarget(i, after ? takeHomeOf : undefined);
    const draw = Sim.ownerDraw(logos, i);
    const money = (v) => (Number.isFinite(v) ? Sim.round2(v) : null);
    return {
      version: 1,
      generatedFor: "JoobQ break-even simulator",
      taxYear: Tax.TAX_2025.year,
      state: { inputs: i, mode: state.mode, entity: state.entity, salaryShare: state.salaryShare },
      results: {
        arpu: money(u.arpu), blendedFee: money(u.blendedFee), net: money(u.net), margin: u.margin,
        breakEvenLogos: Number.isFinite(Sim.breakEvenLogos(i)) ? Sim.breakEvenLogos(i) : null,
        logosForTarget: Number.isFinite(logos) ? logos : null,
        mrr: money(Sim.mrr(logos, i)), ownerDraw: money(draw),
        takeHome: after ? money(takeHomeOf(draw)) : null,
      },
    };
  }

  function toJson(snap) {
    return JSON.stringify(snap, null, 2);
  }

  const usd = (v) => (v === null ? "n/a" : "$" + v.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
  const count = (v) => (v === null ? "never" : String(v));

  function toMarkdown(snap) {
    const r = snap.results, after = snap.state.mode === "aftertax";
    const rows = [
      ["Monthly price", usd(snap.state.inputs.monthlyPrice)], ["ARPU", usd(r.arpu)], ["Fee", usd(r.blendedFee)],
      ["Net contribution", usd(r.net)], ["Margin", (r.margin * 100).toFixed(2) + "%"],
      ["Break-even logos", count(r.breakEvenLogos)], ["Logos for target", count(r.logosForTarget)],
      ["MRR at target", usd(r.mrr)], ["Owner draw (pre-tax)", usd(r.ownerDraw)],
    ];
    if (after) rows.push(["After-tax personal cash", usd(r.takeHome)]);
    const lines = ["# " + snap.generatedFor, "", "| Metric | Value |", "| --- | --- |"];
    rows.forEach(([k, v]) => lines.push(`| ${k} | ${v} |`));
    lines.push("", "## Assumptions", "");
    Object.entries(snap.state.inputs).forEach(([k, v]) => lines.push(`- ${k}: ${v}`));
    lines.push(`- mode: ${snap.state.mode}`);
    if (after) lines.push(`- entity: ${snap.state.entity}`, `- salaryShare: ${snap.state.salaryShare}`, "", `Estimate, not tax advice. Single filer, ${snap.taxYear} law.`);
    return lines.join("\n") + "\n";
  }

  const api = { snapshot, toJson, toMarkdown };
  if (typeof module !== "undefined") module.exports = api; else globalThis.Exporter = api;
})();
