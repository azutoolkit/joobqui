// The one place the legal pages read the company's facts from. The Markdown documents in this folder use {{tokens}}
// (see src/lib/remark-legal-tokens.mjs); the layout, the sitemap and scripts/check-legal.mjs read this too. A value that
// is not known yet is a "[PLACEHOLDER: ...]" string: the built pages list them, and `reviewed: false` refuses any left.
// Entity name: the owner's decision of 2026-11-19 (no comma; it must match the certificate of formation). The site
// footer, the docs footer and the pages' Organization metadata read it from here too: change it here only.

import catalog from '../data/catalog.generated.mjs';
import { pricingFacts } from '../lib/pricing-facts.mjs';

/** @typedef {{ companyName: string, entityType: string, formationState: string, governingState: string, websiteUrl: string, portalUrl: string, contactEmail: string, privacyEmail: string, supportEmail: string, billingEmail: string, securityEmail: string, abuseEmail: string, postalAddress: { street: string, city: string, region: string, postalCode: string, country: string, countryName: string }, mailingAddress: string, effectiveDate: string, lastUpdated: string, reviewed: boolean }} LegalConfig */

// Prices and deployment limits the terms quote, from catalog/pricing.json: {{priceProMonthly}} ... in the Markdown, never typed there.
const { pro, enterprise } = pricingFacts(catalog);

const postalAddress = { street: '111 Town Square Pl Ste 1238 PMB 739610', city: 'Jersey City', region: 'New Jersey', postalCode: '07310-1810', country: 'US', countryName: 'United States' };

/** @type {LegalConfig & Record<string, string | boolean>} */
export const legalConfig = {
  priceProMonthly: pro.monthly,
  priceProYearly: pro.yearly,
  priceExtraMonthly: pro.extraMonthly,
  priceExtraYearly: pro.extraYearly,
  priceEnterpriseYearly: enterprise.yearly,
  // Deployment limits, from the same catalog: Pro's own, the most extras Pro sells and the total, Enterprise's.
  deploymentsPro: pro.deployments,
  extraDeploymentsMax: pro.extraMax,
  deploymentsProTotal: pro.extraTotal,
  deploymentsEnterprise: enterprise.deployments,
  companyName: 'JoobQ LLC',
  entityType: 'limited liability company',
  formationState: 'New Jersey',
  governingState: 'New Jersey',
  websiteUrl: 'https://www.joobq.io',
  portalUrl: 'https://app.joobq.io',
  contactEmail: 'support@joobq.io',
  privacyEmail: 'support@joobq.io',
  supportEmail: 'support@joobq.io',
  billingEmail: 'support@joobq.io',
  securityEmail: 'support@joobq.io',
  abuseEmail: 'support@joobq.io',
  // The company's mailing address, supplied by the owner (2026-11-19): a private mailbox. Never put a registered-agent or
  // home address here. The pages print mailingAddress; the Organization metadata reads the parts.
  postalAddress,
  mailingAddress: `${postalAddress.street}, ${postalAddress.city}, ${postalAddress.region} ${postalAddress.postalCode}, ${postalAddress.countryName}`,
  effectiveDate: '2026-11-19',
  lastUpdated: '2026-11-19',
  // false while counsel has not signed the texts off: every page shows the draft banner. Flip it only then.
  reviewed: false,
};
