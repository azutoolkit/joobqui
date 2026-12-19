import { sovereignty } from './pricing';
import { site } from './site.config';

// The brief an engineer sends to whoever signs off (/enterprise-ready). It states nothing the pricing page does not:
// what is free and what is included (pricing.ts, faq.ts "Is anything limited or paid?"), and the data statements of
// `sovereignty`, each backed by docs/site.
export const enterpriseReady = {
  title: 'Enterprise ready: the brief for whoever signs off',
  description:
    'One page for a CTO or engineering leader: what JoobQ costs, where your data stays, what the server depends on, how it is licensed, and how to get help.',
  eyebrow: 'For engineering leaders',
  heading: 'The one-page brief for whoever signs off',
  intro:
    'An engineer on your team wants to run JoobQ. This page answers the questions a CTO asks first: cost, data, vendor risk and licence. Print it or forward it.',
  cost: {
    title: 'Free to run',
    body: 'JoobQ, JoobQ Pro, the worker SDKs and the JoobQUI server cost nothing. Jobs, queues, workers, console accounts, deployments and server instances are not counted. Single sign-on and audit log streaming are part of every server.',
    note: 'You run the infrastructure it needs: the server, Redis and PostgreSQL, in your own network.',
  },
  data: { title: 'Self-hosted: your network, your data', items: sovereignty.items },
  openSource: {
    title: 'MIT licensed, no key',
    body: 'The JoobQ queue, JoobQ Pro (the workflow engine), every worker SDK and the JoobQUI server are MIT licensed. The server needs no licence key and makes no call to JoobQ, so it does not depend on us to keep running.',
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
  next: {
    title: 'Try it in staging first',
    body: 'The quickstart puts a server on your own host and runs a first worker in your language. If your team wants paid support or help with a rollout, write to us.',
    primary: { label: 'Start the quickstart', href: '/docs/quickstart.html' },
    secondary: { label: 'Contact us', href: site.contactUrl },
  },
};
