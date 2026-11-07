import { defineConfig } from 'vitepress'

// The JoobQ documentation site. Pages are Markdown under docs/site/; the reference pages and the code-sample partials are
// generated (docs/scripts/generate.mjs) before every build. Every code sample is a region of a conformance worker.
const develop = [
  { text: 'SDKs: install and connect', link: '/develop/' },
  { text: 'Jobs', link: '/develop/jobs' },
  { text: 'Unique jobs', link: '/develop/unique-jobs' },
  { text: 'Queue throttling and controls', link: '/develop/throttling' },
  { text: 'Rate limiting', link: '/develop/rate-limiting' },
  { text: 'Batch enqueue and batches', link: '/develop/batches' },
  { text: 'Dead letters', link: '/develop/dead-letters' },
  { text: 'Payload encryption', link: '/develop/encryption' },
  { text: 'Middleware and app context', link: '/develop/middleware' },
  { text: 'Schedules', link: '/develop/schedules' },
  { text: 'Alerts', link: '/develop/alerts' },
  { text: 'Comparisons', link: '/develop/comparisons' },
]
const workflows = [
  { text: 'Durable workflows', link: '/develop/workflows/' },
  { text: 'Parallel, sequence and after', link: '/develop/workflows/composition' },
  { text: 'Retries, timeouts, heartbeats', link: '/develop/workflows/failures' },
  { text: 'Sagas and compensation', link: '/develop/workflows/sagas' },
  { text: 'Signals and timers', link: '/develop/workflows/signals-timers' },
  { text: 'Queries and client reads', link: '/develop/workflows/queries' },
  { text: 'Conditions, children, continue-as-new', link: '/develop/workflows/constructs' },
  { text: 'Operating runs', link: '/develop/workflows/operations' },
  { text: 'Coming next', link: '/develop/workflows/coming' },
]

export default defineConfig({
  title: 'JoobQ',
  description: 'Background jobs and durable workflows for nine languages: JoobQ Core, JoobQ Pro and the JoobQUI console.',
  cleanUrls: true,
  lastUpdated: false,
  srcExclude: ['snippets/**'],
  base: process.env.DOCS_BASE || '/',
  markdown: { lineNumbers: false },
  head: [['meta', { name: 'theme-color', content: '#4f46e5' }]],
  themeConfig: {
    nav: [
      { text: 'Evaluate', link: '/evaluate/' },
      { text: 'Operate', link: '/operate/' },
      { text: 'Develop', link: '/develop/' },
      { text: 'Reference', link: '/reference/' },
      { text: 'Troubleshooting', link: '/troubleshooting/' },
    ],
    sidebar: [
      { text: 'Start', items: [{ text: 'Introduction', link: '/' }, { text: 'Quickstart', link: '/quickstart' }] },
      {
        text: 'Evaluate',
        items: [
          { text: 'Understanding JoobQ', link: '/evaluate/' },
          { text: 'Architecture and deployment', link: '/evaluate/architecture' },
          { text: 'Security model', link: '/evaluate/security' },
          { text: 'Licensing: Core and Pro', link: '/evaluate/licensing' },
          { text: 'Feature matrix', link: '/reference/feature-matrix' },
        ],
      },
      {
        text: 'Operate',
        items: [
          { text: 'Self-hosted server', link: '/operate/' },
          { text: 'Licence and Pro key', link: '/operate/licence' },
          { text: 'Accounts, SSO, 2FA, roles', link: '/operate/access' },
          { text: 'Workers and instances', link: '/operate/workers' },
          { text: 'Monitoring', link: '/operate/monitoring' },
          { text: 'Backups and retention', link: '/operate/retention' },
          { text: 'Auditing', link: '/operate/auditing' },
          { text: 'Upgrading', link: '/operate/upgrading' },
        ],
      },
      { text: 'Develop', items: develop },
      { text: 'Workflows', badge: 'Pro', items: workflows },
      {
        text: 'Guides',
        items: [
          { text: 'How-to guides', link: '/how-to/' },
          { text: 'Best practices', link: '/best-practices' },
          { text: 'Troubleshooting', link: '/troubleshooting/' },
        ],
      },
      {
        text: 'Reference',
        items: [
          { text: 'Overview', link: '/reference/' },
          { text: 'Configuration', link: '/reference/configuration' },
          { text: 'REST API', link: '/reference/rest-api' },
          { text: 'Command line', link: '/reference/cli' },
          { text: 'Error codes', link: '/reference/errors' },
          { text: 'Roles and permissions', link: '/reference/roles' },
          { text: 'Feature matrix', link: '/reference/feature-matrix' },
          { text: 'Pro features index', link: '/reference/pro-index' },
        ],
      },
    ],
    search: { provider: 'local' },
    outline: { level: [2, 3] },
    socialLinks: [{ icon: 'github', link: 'https://github.com/azutoolkit/joobqui' }],
    footer: { message: 'JoobQ Core is MIT licensed. JoobQ Pro needs a licence key.' },
  },
})
