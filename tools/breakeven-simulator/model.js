/* Break-even simulator model. Money in USD, rates as fractions, time in months.
 * Computed unrounded; round2 is for display and assertions only. */
(function () {
  const DEFAULTS = {
    monthlyPrice: 149, annualMultiple: 10, annualShare: 0.4, feePct: 0.05,
    feeFixed: 0.5, fixedOpex: 125, reservePct: 0, target: 25000, setupCost: 125,
    visitors: 4000, visitorToOss: 0.04, ossToPro: 0.03, churn: 0.015,
    ticketsPerLogoPerMonth: 0.15, minutesPerTicket: 10,
  };

  const withDefaults = (inputs) => Object.assign({}, DEFAULTS, inputs);

  /** Round USD to cents (display only). */
  const round2 = (value) => Math.round(value * 100) / 100;

  /** Per-logo USD: annual price, fees per payment, monthly ARPU, blended fee, net and margin (fraction). */
  function unitEconomics(inputs) {
    const i = withDefaults(inputs);
    const annualPrice = i.monthlyPrice * i.annualMultiple;
    const feeMonthly = i.feePct * i.monthlyPrice + i.feeFixed;
    const feeAnnual = i.feePct * annualPrice + i.feeFixed;
    const monthlyShare = 1 - i.annualShare;
    const arpu = monthlyShare * i.monthlyPrice + (i.annualShare * annualPrice) / 12;
    const blendedFee = monthlyShare * feeMonthly + (i.annualShare * feeAnnual) / 12;
    const net = arpu - blendedFee;
    return { annualPrice, feeMonthly, feeAnnual, arpu, blendedFee, net, margin: net / arpu };
  }

  /** Monthly recurring revenue in USD for n paying logos. */
  function mrr(n, inputs) {
    return n * unitEconomics(inputs).arpu;
  }

  /** Monthly owner draw in USD for n logos, after fixed opex and the reserve. */
  function ownerDraw(n, inputs) {
    const i = withDefaults(inputs);
    return (n * unitEconomics(i).net - i.fixedOpex) * (1 - i.reservePct);
  }

  /** USD collected on day 1 from n new logos, net of fees (annual plans prepay the year). */
  function day1Cash(n, inputs) {
    const i = withDefaults(inputs);
    const u = unitEconomics(i);
    return n * i.annualShare * (u.annualPrice - u.feeAnnual) +
      n * (1 - i.annualShare) * (i.monthlyPrice - u.feeMonthly);
  }

  /** Nudge a closed-form estimate by one so ok(n) holds and ok(n - 1) does not (floating-point guard). */
  const settle = (n, ok) => (!ok(n) ? n + 1 : n > 0 && ok(n - 1) ? n - 1 : n);

  /** Fewest logos whose net covers the fixed opex (0 when there is none, Infinity when net <= 0). */
  function breakEvenLogos(inputs) {
    const i = withDefaults(inputs);
    const net = unitEconomics(i).net;
    if (i.fixedOpex <= 0) return 0;
    if (net <= 0) return Infinity;
    return settle(Math.ceil(i.fixedOpex / net), (n) => n * net >= i.fixedOpex);
  }

  /** Fewest logos whose monthly personal cash (takeHome of the owner draw, USD) reaches the target; Infinity if none up to 1e7. */
  function logosForTarget(inputs, takeHome) {
    const i = withDefaults(inputs);
    const net = unitEconomics(i).net;
    if (net <= 0 || i.reservePct >= 1) return Infinity;
    if (!takeHome) {
      const n = Math.ceil((i.target / (1 - i.reservePct) + i.fixedOpex) / net);
      return settle(Math.max(n, 0), (k) => ownerDraw(k, i) >= i.target);
    }
    const ok = (k) => takeHome(ownerDraw(k, i)) >= i.target;
    if (ok(0)) return 0;
    let lo = 0, hi = 1;
    while (!ok(hi)) {
      lo = hi;
      hi *= 2;
      if (hi > 1e7) return Infinity;
    }
    while (hi - lo > 1) {
      const mid = Math.floor((lo + hi) / 2);
      if (ok(mid)) hi = mid; else lo = mid;
    }
    return hi;
  }

  /** Month-by-month USD cash for `months` months: rows {month, signups (logos/month), logos, mrr, cashIn, cumulativeCash} and paybackMonth (first month with cumulativeCash >= 0, else null). Annual cohorts renew every 12 months, surviving (1 - churn)^12 per renewal. */
  function projection(inputs, months = 24) {
    const i = withDefaults(inputs);
    const u = unitEconomics(i);
    const signups = i.visitors * i.visitorToOss * i.ossToPro;
    const survive12 = Math.pow(1 - i.churn, 12);
    const annualCash = signups * i.annualShare * (u.annualPrice - u.feeAnnual);
    const rows = [];
    let logos = 0, cumulativeCash = -i.setupCost, renewals = 0, factor = 1, paybackMonth = null;
    for (let month = 1; month <= months; month++) {
      logos = logos * (1 - i.churn) + signups;
      if (month > 12 && (month - 1) % 12 === 0) { factor *= survive12; renewals += factor; }
      const cashIn = logos * (1 - i.annualShare) * (i.monthlyPrice - u.feeMonthly) +
        annualCash * (1 + renewals) - i.fixedOpex;
      cumulativeCash += cashIn;
      if (paybackMonth === null && cumulativeCash >= 0) paybackMonth = month;
      rows.push({ month, signups, logos, mrr: logos * u.arpu, cashIn, cumulativeCash });
    }
    return { rows, paybackMonth };
  }

  /** First month (1..maxMonths) whose monthly personal cash (takeHome of the owner draw; the draw itself when absent) meets the target, else null. */
  function monthsToTarget(inputs, maxMonths = 120, takeHome = (d) => d) {
    const i = withDefaults(inputs);
    const hit = projection(i, maxMonths).rows.find((r) => takeHome(ownerDraw(r.logos, i)) >= i.target);
    return hit ? hit.month : null;
  }

  /** Grid of monthsToTarget: cells[churnIndex][priceIndex] for monthly USD prices and monthly churn fractions. */
  function sensitivityMatrix(inputs, prices, churns, takeHome) {
    const cells = churns.map((churn) => prices.map((monthlyPrice) => monthsToTarget({ ...inputs, monthlyPrice, churn }, 120, takeHome)));
    return { prices, churns, cells };
  }

  /** Support hours per week for a number of logos. */
  function supportHoursPerWeek(logos, inputs) {
    const i = withDefaults(inputs);
    return (logos * i.ticketsPerLogoPerMonth * i.minutesPerTicket) / 60 / (52 / 12);
  }

  const api = { DEFAULTS, round2, unitEconomics, mrr, ownerDraw, day1Cash, breakEvenLogos, logosForTarget, projection, monthsToTarget, sensitivityMatrix, supportHoursPerWeek };
  if (typeof module !== "undefined") module.exports = api; else globalThis.Simulator = api;
})();
