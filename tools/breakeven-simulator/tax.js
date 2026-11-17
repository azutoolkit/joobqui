/* 2025 single-filer estimate, not tax advice. USD per year, rates as fractions. */
(function () {
  const TAX_2025 = {
    year: 2025,
    federal: { standardDeduction: 15750, brackets: [[11925, 0.10], [48475, 0.12], [103350, 0.22], [197300, 0.24],
      [250525, 0.32], [626350, 0.35], [Infinity, 0.37]] },
    nj: { brackets: [[20000, 0.014], [35000, 0.0175], [40000, 0.035], [75000, 0.05525], [500000, 0.0637],
      [1000000, 0.0897], [Infinity, 0.1075]] },
    payroll: { ssRate: 0.124, ssWageBase: 176100, medicareRate: 0.029, additionalMedicareRate: 0.009,
      additionalMedicareThreshold: 200000, seFactor: 0.9235 },
  };

  /** Progressive tax in USD on taxable income; brackets are [upper bound, marginal rate]. */
  function bracketTax(income, brackets) {
    let tax = 0, lower = 0;
    for (const [upper, rate] of brackets) {
      if (income <= lower) break;
      tax += (Math.min(income, upper) - lower) * rate;
      lower = upper;
    }
    return tax;
  }

  /** Annual USD { payroll, federal, nj, total, net } on a profit, for entity "llc" or "scorp" (salaryShare of profit as wages). */
  function afterTax(annualProfit, { entity, salaryShare = 0 } = {}) {
    if (annualProfit <= 0) return { payroll: 0, federal: 0, nj: 0, total: 0, net: annualProfit };
    const p = TAX_2025.payroll, profit = annualProfit;
    let payroll, deductible, njBase;
    if (entity === "scorp") {
      const wages = salaryShare * profit;
      const half = (p.ssRate / 2) * Math.min(wages, p.ssWageBase) + (p.medicareRate / 2) * wages;
      payroll = 2 * half + p.additionalMedicareRate * Math.max(0, wages - p.additionalMedicareThreshold);
      deductible = half;
      njBase = profit - half;
    } else {
      const base = profit * p.seFactor;
      const regular = p.ssRate * Math.min(base, p.ssWageBase) + p.medicareRate * base;
      payroll = regular + p.additionalMedicareRate * Math.max(0, base - p.additionalMedicareThreshold);
      deductible = regular / 2;
      njBase = profit;
    }
    const federal = bracketTax(Math.max(0, profit - deductible - TAX_2025.federal.standardDeduction), TAX_2025.federal.brackets);
    const nj = bracketTax(njBase, TAX_2025.nj.brackets);
    const total = payroll + federal + nj;
    return { payroll, federal, nj, total, net: profit - total };
  }

  const api = { TAX_2025, bracketTax, afterTax };
  if (typeof module !== "undefined") module.exports = api; else globalThis.Tax = api;
})();
