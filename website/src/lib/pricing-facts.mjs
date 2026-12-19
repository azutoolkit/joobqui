// The amounts and limits of the frozen catalog (catalog/pricing.json, via the generated copy), formatted for the one
// reader left: the legal texts, through src/legal/legal-config.mjs. Nothing is sold and no page of the site prints them
// (see the head of script/catalog.mjs). A catalog value that cannot be printed exactly throws, so the build fails
// instead of showing a wrong amount.
const grouped = (n) => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',');

/** 1200 -> "$12", 123400 -> "$1,234", 1205 -> "$12.05". */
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
      // `max: null` is no stated cap: no maximum and no total to print.
      extraMax: pro.extra_deployment.max === null ? null : String(pro.extra_deployment.max),
      extraTotal: pro.extra_deployment.max === null ? null : String(pro.limits.deployments + pro.extra_deployment.max),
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
