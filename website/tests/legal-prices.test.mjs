import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { pricingFacts } from '../src/lib/pricing-facts.mjs';
import catalog from '../src/data/catalog.generated.mjs';
import { legalConfig } from '../src/legal/legal-config.mjs';

const terms = readFileSync(new URL('../src/legal/terms-of-service.md', import.meta.url), 'utf8');
const { pro, enterprise } = pricingFacts(catalog);

test('the legal config offers the catalog prices as tokens', () => {
  assert.deepEqual(
    {
      priceProMonthly: legalConfig.priceProMonthly,
      priceProYearly: legalConfig.priceProYearly,
      priceExtraMonthly: legalConfig.priceExtraMonthly,
      priceExtraYearly: legalConfig.priceExtraYearly,
      priceEnterpriseMonthly: legalConfig.priceEnterpriseMonthly,
      priceEnterpriseYearly: legalConfig.priceEnterpriseYearly,
    },
    { priceProMonthly: pro.monthly, priceProYearly: pro.yearly, priceExtraMonthly: pro.extraMonthly, priceExtraYearly: pro.extraYearly, priceEnterpriseMonthly: enterprise.monthlyEquivalent, priceEnterpriseYearly: enterprise.yearly },
  );
});

test('the terms type no catalog price, they use the tokens', () => {
  for (const amount of [pro.monthly, pro.yearly, pro.extraMonthly, pro.extraYearly, enterprise.monthlyEquivalent, enterprise.yearly]) {
    assert.ok(!terms.includes(amount), `${amount} is typed in terms-of-service.md`);
  }
  for (const token of ['priceProMonthly', 'priceProYearly', 'priceExtraMonthly', 'priceExtraYearly', 'priceEnterpriseMonthly', 'priceEnterpriseYearly']) {
    assert.ok(terms.includes(`{{${token}}}`), `{{${token}}} is not used`);
  }
});
