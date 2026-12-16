import { licenceTerms, sovereignty } from './pricing';

// The brief an engineer sends to whoever signs off (/enterprise-ready). The data and licence statements are the ones
// the pricing page already makes (`sovereignty`, `licenceTerms`, each backed by docs/site), so this page cannot say
// more than the product does.

export const enterpriseReady = {
  title: 'Enterprise ready: the brief for whoever signs off',
  description:
    'One page for a CTO or engineering leader: what JoobQ costs (nothing: it is MIT licensed), where your data stays, what the server depends on, and how to try it.',
  eyebrow: 'For engineering leaders',
  heading: 'The one-page brief for whoever signs off',
  intro:
    'An engineer on your team wants to run JoobQ. This page answers the questions a CTO asks first: cost, data, vendor risk, and terms. Print it or forward it.',
  cost: {
    title: 'Free and open source',
    body: 'Every part is released under the MIT License. There is no licence fee and nothing that counts jobs, retries, queues, workers, servers or console accounts.',
    rows: [
      { plan: 'JoobQ', price: 'Free · MIT', scope: 'The job queue for Crystal, and the worker SDKs' },
      { plan: 'JoobQ Pro', price: 'Free · MIT', scope: 'Durable workflows, batches, rate limits, alerts' },
      { plan: 'JoobQUI', price: 'Free · MIT', scope: 'The self-hosted console and SDK gateway, single sign-on and audit streaming included' },
    ],
    note: 'What you pay for is the infrastructure it needs: the server, Redis and PostgreSQL, in your own network.',
  },
  data: { title: 'Self-hosted: your network, your data', items: sovereignty.items },
  licence: {
    title: 'Licence terms without surprises',
    items: licenceTerms,
  },
  openSource: {
    title: 'Open source, all of it',
    body: 'The JoobQ queue, the JoobQ Pro workflow engine, the JoobQUI server and every worker SDK are MIT licensed. Read the source, build it yourself, fork it if you must.',
    link: { label: 'JoobQ on GitHub', href: 'https://github.com/azutoolkit/joobq' },
  },
  documents: {
    title: 'Documents for your review',
    links: [
      sovereignty.brief,
      { label: 'Architecture', href: '/docs/evaluate/architecture.html' },
      { label: 'Terms of Service', href: '/terms' },
      { label: 'Privacy Policy', href: '/privacy' },
    ],
  },
  tryIt: {
    title: 'Try it in staging first',
    body: 'There is no trial to start and no sales call: run one container, point it at a Redis and a PostgreSQL, and run a worker. The Quickstart takes it from there.',
    primary: { label: 'Read the quickstart', href: '/docs/quickstart.html' },
    secondary: { label: 'View the source', href: 'https://github.com/azutoolkit/joobqui' },
  },
};
