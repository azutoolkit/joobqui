import { pricingFacts } from '../lib/pricing-facts.mjs';
import catalog from './catalog.generated.mjs';
import { licenceTerms, sovereignty } from './pricing';
import { controlPlaneUrl, site } from './site.config';

// The brief an engineer sends to whoever signs off (/enterprise-ready). Amounts come from catalog/pricing.json through
// pricingFacts; the data and licence statements are the ones the pricing page already makes (`sovereignty`,
// `licenceTerms`, each backed by docs/site), so this page cannot say more than the product does.
const facts = pricingFacts(catalog);

export const enterpriseReady = {
  title: 'Enterprise ready: the brief for whoever signs off',
  description:
    'One page for a CTO or engineering leader: what JoobQ costs, where your data stays, what happens if the licence service is unreachable, what is open source, and how to try it.',
  eyebrow: 'For engineering leaders',
  heading: 'The one-page brief for whoever signs off',
  intro:
    'An engineer on your team wants to run JoobQ. This page answers the questions a CTO asks first: cost, data, vendor risk, and terms. Print it or forward it.',
  cost: {
    title: 'A flat price per deployment',
    body: 'The licence counts deployments and server instances. It never counts jobs, retries, queues, workers or console accounts.',
    rows: [
      { plan: 'Pro', price: `${facts.pro.monthly} / month or ${facts.pro.yearly} / year`, scope: `${facts.pro.deploymentsLabel}, unlimited accounts and workers` },
      { plan: 'Each additional Pro deployment', price: `${facts.pro.extraMonthly} / month or ${facts.pro.extraYearly} / year`, scope: 'Staging counts as a deployment' },
      { plan: 'Enterprise', price: `From ${facts.enterprise.yearly} / year, by invoice`, scope: `${facts.enterprise.deploymentsLabel}, single sign-on, audit streaming` },
    ],
    note: 'You also run the infrastructure it needs: the server, Redis and PostgreSQL, in your own network.',
  },
  data: { title: 'Self-hosted: your network, your data', items: sovereignty.items },
  licence: {
    title: 'Licence terms without surprises',
    items: licenceTerms,
  },
  openSource: {
    title: 'An open-source core',
    body: 'The JoobQ queue and every worker SDK are MIT licensed. The paid plan licenses the self-hosted JoobQUI server and JoobQ Pro, the workflow engine.',
    link: { label: 'JoobQ on GitHub', href: 'https://github.com/azutoolkit/joobq' },
  },
  documents: {
    title: 'Documents for your review',
    links: [
      sovereignty.brief,
      { label: 'Data Processing Addendum', href: '/dpa' },
      { label: 'Subprocessors', href: '/subprocessors' },
      { label: 'Terms of Service', href: '/terms' },
      { label: 'Privacy Policy', href: '/privacy' },
    ],
  },
  trial: {
    title: 'Try it in staging first',
    body: 'A 14-day trial, once per organization, with JoobQ Pro and no card. No sales call: an admin starts it in the portal and connects one server, the same way a paid one connects.',
    primary: { label: 'Start the trial', href: controlPlaneUrl },
    secondary: { label: 'Talk to us', href: site.contactUrl },
  },
};
