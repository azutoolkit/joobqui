// The amounts and limits the pricing cards print, formatted from catalog/pricing.json (via the generated copy): copy never
// retypes them. A catalog value that cannot be printed exactly throws, so the build fails instead of showing a wrong price.
const grouped = (n) => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',');

/** 7900 -> "$79", 478800 -> "$4,788", 7905 -> "$79.05". */
export function usd(cents) {
  if (!Number.isSafeInteger(cents) || cents < 0) throw new RangeError(`not a whole, non-negative number of cents: ${cents}`);
  const rest = cents % 100;
  return `$${grouped(Math.floor(cents / 100))}${rest ? `.${String(rest).padStart(2, '0')}` : ''}`;
}

const monthlyEquivalent = (yearlyCents) => {
  if (yearlyCents % 12 !== 0) throw new RangeError(`${yearlyCents} cents a year is not a whole number of cents a month`);
  return usd(yearlyCents / 12);
};
const deployments = (n) => `${n} deployment${n === 1 ? '' : 's'}`;
const seats = (limit) => (limit === 'unlimited' ? 'Unlimited' : String(limit));

export function pricingFacts({ tiers: { pro, enterprise } }) {
  return {
    pro: {
      monthly: usd(pro.prices.monthly.cents),
      yearly: usd(pro.prices.yearly.cents),
      extraMonthly: usd(pro.extra_deployment.prices.monthly.cents),
      extraYearly: usd(pro.extra_deployment.prices.yearly.cents),
      deployments: String(pro.limits.deployments),
      deploymentsLabel: deployments(pro.limits.deployments),
      seats: seats(pro.limits.seats),
      sso: pro.limits.sso,
    },
    enterprise: {
      monthlyEquivalent: monthlyEquivalent(enterprise.prices.yearly.cents),
      yearly: usd(enterprise.prices.yearly.cents),
      deployments: String(enterprise.limits.deployments),
      deploymentsLabel: deployments(enterprise.limits.deployments),
      seats: seats(enterprise.limits.seats),
      sso: enterprise.limits.sso,
    },
  };
}
