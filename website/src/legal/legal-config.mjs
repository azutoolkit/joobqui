// The one place the legal pages read the company's facts from. The Markdown documents in this folder use {{tokens}}
// (see src/lib/remark-legal-tokens.mjs); the layout, the sitemap and scripts/check-legal.mjs read this too. A value that
// is not known yet is a "[PLACEHOLDER: ...]" string: the built pages list them, and `reviewed: true` refuses any left.
// Entity name: the owner's decision of 2026-11-19 (no comma; it must match the certificate of formation). The site
// footer, the docs footer and the pages' Organization metadata read it from here too: change it here only.

const postalAddress = { street: '111 Town Square Pl Ste 1238 PMB 739610', city: 'Jersey City', region: 'New Jersey', postalCode: '07310-1810', country: 'US', countryName: 'United States' };

/** @type {LegalConfig & Record<string, string | boolean>} */
export const legalConfig = {
  // FROZEN, PENDING THE OWNER'S REVIEW OF THE LEGAL TEXTS. JoobQ is now free, MIT-licensed software and nothing is sold,
  // but terms-of-service.md still quotes these tokens in its sections on subscriptions and fees. They are the last
  // commercial values (the former catalog/pricing.json), kept only so those pages keep building word for word until
  // the owner rewrites them. Remove them with the passages that use them.
  priceProMonthly: '$149',
  priceProYearly: '$1,490',
  priceExtraMonthly: '$75',
  priceExtraYearly: '$750',
  deploymentsPro: '1',
  deploymentsEnterprise: '100',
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
  lastUpdated: '2026-11-23',
  // false shows the draft banner and noindex on every legal page. The owner approved publication on 2026-11-20 (no counsel sign-off); true removes both.
  reviewed: true,
};
