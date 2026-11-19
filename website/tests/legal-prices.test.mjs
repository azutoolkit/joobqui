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
      priceEnterpriseYearly: legalConfig.priceEnterpriseYearly,
    },
    { priceProMonthly: pro.monthly, priceProYearly: pro.yearly, priceExtraMonthly: pro.extraMonthly, priceExtraYearly: pro.extraYearly, priceEnterpriseYearly: enterprise.yearly },
  );
});

test('the terms type no catalog price, they use the tokens', () => {
  for (const amount of [pro.monthly, pro.yearly, pro.extraMonthly, pro.extraYearly, enterprise.monthlyEquivalent, enterprise.yearly]) {
    assert.ok(!terms.includes(amount), `${amount} is typed in terms-of-service.md`);
  }
  for (const token of ['priceProMonthly', 'priceProYearly', 'priceExtraMonthly', 'priceExtraYearly', 'priceEnterpriseYearly']) {
    assert.ok(terms.includes(`{{${token}}}`), `{{${token}}} is not used`);
  }
});

const legal = (name) => readFileSync(new URL(`../src/legal/${name}.md`, import.meta.url), 'utf8');

test('the legal config offers the catalog deployment limits as tokens', () => {
  assert.deepEqual(
    {
      deploymentsPro: legalConfig.deploymentsPro,
      deploymentsEnterprise: legalConfig.deploymentsEnterprise,
    },
    { deploymentsPro: pro.deployments, deploymentsEnterprise: enterprise.deployments },
  );
});

test('the terms state the deployment limits from the catalog, and no cap on extra Pro deployments', () => {
  for (const page of ['../src/data/pricing.ts', '../src/data/faq.ts', '../src/components/RoiCalculator.astro', '../src/legal/terms-of-service.md', '../src/legal/refund-policy.md']) {
    const text = readFileSync(new URL(page, import.meta.url), 'utf8');
    assert.ok(!/further deployments|more is Enterprise|more than that is Enterprise|extraDeploymentsMax|deploymentsProTotal|extraMax|extraTotal/.test(text), `${page} still caps the extra Pro deployments`);
  }
  for (const token of ['deploymentsPro', 'deploymentsEnterprise']) {
    assert.ok(terms.includes(`{{${token}}}`), `{{${token}}} is not used in terms-of-service.md`);
  }
});

test('the refund policy types no catalog price, it uses the tokens', () => {
  for (const name of ['refund-policy']) {
    const text = legal(name);
    for (const amount of [pro.monthly, pro.yearly, pro.extraMonthly, pro.extraYearly, enterprise.monthlyEquivalent, enterprise.yearly]) {
      assert.ok(!text.includes(amount), `${amount} is typed in ${name}.md`);
    }
    assert.ok(text.includes('{{priceEnterpriseYearly}}'), `${name}.md does not quote the Enterprise price by token`);
  }
});

test('the legal config no longer offers an Enterprise monthly equivalent', () => {
  assert.equal(legalConfig.priceEnterpriseMonthly, undefined);
  for (const name of ['terms-of-service', 'refund-policy']) {
    assert.ok(!legal(name).includes('{{priceEnterpriseMonthly}}'), `{{priceEnterpriseMonthly}} is still used in ${name}.md`);
  }
});

test("the Terms' Enterprise row and the pricing card agree: from the catalog's yearly price, by invoice", () => {
  const card = readFileSync(new URL('../src/data/pricing.ts', import.meta.url), 'utf8');
  const enterpriseCard = card.slice(card.indexOf("id: 'enterprise'"));
  assert.ok(enterpriseCard.includes('price: `From ${facts.enterprise.yearly}`'), 'the Enterprise card does not say From + the catalog yearly price');
  assert.match(enterpriseCard, /period: '\/ year, by invoice'/);

  const row = terms.split('\n').find((line) => line.startsWith('| **Enterprise** |'));
  assert.ok(row, 'the Terms have no Enterprise row');
  const price = row.split('|')[2].trim();
  assert.equal(price, 'From {{priceEnterpriseYearly}} per year, by order form and invoice');
  assert.equal(legalConfig.priceEnterpriseYearly, enterprise.yearly);
  assert.ok(!/\[OWNER:[^\]]*self-serve checkout/.test(terms), 'the Terms still leave the Enterprise ordering channel open');
  assert.ok(!/\[OWNER:[^\]]*self-serve checkout/.test(legal('refund-policy')), 'the refund policy still leaves the Enterprise ordering channel open');
});
