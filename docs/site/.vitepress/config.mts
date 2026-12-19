import { defineConfig } from 'vitepress'
import { readFileSync } from 'node:fs'
import { legalConfig } from '../../../website/src/legal/legal-config.mjs'

// The JoobQ documentation site. Pages are Markdown under docs/site/; the reference pages and the code-sample partials are
// generated (docs/scripts/generate.mjs) before every build. Every code sample is a region of a worker the docs gates run.
const develop = [
  { text: 'SDKs: install and connect', link: '/develop/' },
  { text: 'Jobs', link: '/develop/jobs' },
  { text: 'Unique jobs', link: '/develop/unique-jobs' },
  { text: 'Queue throttling and controls', link: '/develop/throttling' },
  { text: 'Rate limiting', link: '/develop/rate-limiting' },
  { text: 'Batch enqueue and batches', link: '/develop/batches' },
  { text: 'Dead letters', link: '/develop/dead-letters' },
  { text: 'Payload encryption', link: '/develop/encryption' },
  { text: 'Middleware and request context', link: '/develop/middleware' },
  { text: 'Request context', link: '/develop/request-context' },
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
  { text: 'Scopes, updates, change gates', link: '/develop/workflows/scopes-updates' },
  { text: 'Operating runs', link: '/develop/workflows/operations' },
  { text: 'Coming next', link: '/develop/workflows/coming' },
]


// The website (website/) serves this site at /docs (website/scripts/build-docs.mjs sets DOCS_BASE=/docs/). The
// "joobq.io" nav link goes back to the website's root, outside this site's base.
const home = (process.env.DOCS_HOME_URL || process.env.SITE_URL || 'https://www.joobq.io').replace(/\/?$/, '/')
// The footer links every legal page of the website, from the website's own list (website/src/legal/docs.json), so a
// new policy appears in both footers. The pages live on the website, outside this site's base.
const legalLinks = (JSON.parse(readFileSync(new URL('../../../website/src/legal/docs.json', import.meta.url), 'utf8')) as { slug: string; short: string; footer: boolean }[])
  .filter((doc) => doc.footer)
  .map((doc) => `<a href="${home}${doc.slug}" target="_self">${doc.short}</a>`)
  .join(' · ')
// The company, from the legal pages' one setting; the year is the build's.
const companyLine = `© ${new Date().getFullYear()} ${legalConfig.companyName}`

export default defineConfig({
  title: 'JoobQ',
  description: 'Background jobs and durable workflows for ten languages: JoobQ Core, JoobQ Pro and the JoobQUI console.',
  // Pages are built as page.html and linked so: Render static sites serve no extensionless page.html. Extensionless URLs
  // (and the old /docs URLs) are redirect stubs written by website/scripts/build-docs.mjs.
  cleanUrls: false,
  lastUpdated: false,
  srcExclude: ['snippets/**'],
  base: process.env.DOCS_BASE || '/',
  // <base>sitemap.xml lists every page; the website's robots.txt names it beside its own sitemap, which leaves the
  // documentation out. VitePress does not put `base` in the addresses, so the hostname carries it.
  sitemap: { hostname: new URL(process.env.DOCS_BASE || '/', home).toString() },
  markdown: {
    lineNumbers: false,
    // A ```mermaid fence is drawn in the browser by theme/Mermaid.vue (themed for light and dark); the source travels
    // URI-encoded so no character of it can break the Vue template.
    config(md) {
      const fence = md.renderer.rules.fence!
      md.renderer.rules.fence = (tokens, idx, options, env, self) => {
        const token = tokens[idx]
        if (token.info.trim() === 'mermaid') return `<Mermaid code="${encodeURIComponent(token.content)}" />\n`
        return fence(tokens, idx, options, env, self)
      }
    },
  },
  // Mermaid and its diagram types load only on pages with a diagram (a dynamic import); its largest chunks are ~680 kB.
  vite: { optimizeDeps: { include: ['mermaid'] }, build: { chunkSizeWarningLimit: 700 } },
  head: [
    ['meta', { name: 'theme-color', content: '#0b0c0e' }],
    ['link', { rel: 'icon', type: 'image/svg+xml', href: `${(process.env.DOCS_BASE || '/').replace(/\/?$/, '/')}joobq-logo.svg` }],
  ],
  themeConfig: {
    logo: '/joobq-logo.svg',
    nav: [
      { text: 'joobq.io / Home', link: home, target: '_self', noIcon: true },
      { text: 'Evaluate', link: '/evaluate/' },
      { text: 'Server', link: '/operate/' },
      { text: 'Workers', link: '/workers/' },
      { text: 'Licensing', link: '/licensing/' },
      { text: 'Develop', link: '/develop/' },
      { text: 'Reference', link: '/reference/' },
      { text: 'Troubleshooting', link: '/troubleshooting/' },
    ],
    sidebar: [
      {
        text: 'Start',
        items: [
          { text: 'Introduction', link: '/' },
          { text: 'Quickstart', link: '/quickstart' },
          { text: 'For developers', link: '/start/developers' },
          { text: 'For infra and platform teams', link: '/start/platform' },
          { text: 'For tech directors and managers', link: '/start/leaders' },
        ],
      },
      {
        text: 'Evaluate',
        items: [
          { text: 'Understanding JoobQ', link: '/evaluate/' },
          { text: 'Architecture and deployment', link: '/evaluate/architecture' },
          { text: 'Security model', link: '/evaluate/security' },
          { text: 'Security and reliability brief', link: '/evaluate/security-and-reliability' },
          { text: 'Licensing: Core and Pro', link: '/evaluate/licensing' },
          { text: 'Feature matrix', link: '/reference/feature-matrix' },
        ],
      },
      {
        text: 'Self-hosted server',
        items: [
          { text: 'Overview', link: '/operate/' },
          {
            text: 'Deploy',
            collapsed: false,
            items: [
              { text: 'How a deployment comes up', link: '/operate/deploy/' },
              { text: 'Docker Compose', link: '/operate/deploy/compose' },
              { text: 'A single container', link: '/operate/deploy/container' },
              { text: 'Unattended install', link: '/operate/deploy/unattended' },
              { text: 'TLS and proxies', link: '/operate/deploy/proxy' },
              { text: 'First sign-in', link: '/operate/deploy/first-steps' },
            ],
          },
          {
            text: 'Scale',
            collapsed: false,
            items: [
              { text: 'More instances', link: '/operate/scale/' },
              { text: 'Capacity', link: '/operate/scale/capacity' },
              { text: 'Benchmarks', link: '/operate/scale/benchmarks' },
            ],
          },
          {
            text: 'Manage',
            collapsed: false,
            items: [
              { text: 'Start, check, stop', link: '/operate/lifecycle' },
              { text: 'Settings in the console', link: '/operate/configuration' },
              { text: 'Licence', link: '/operate/licence' },
              { text: 'Accounts, SSO, 2FA, roles', link: '/operate/access' },
              { text: 'Monitoring', link: '/operate/monitoring' },
              { text: 'Backups and retention', link: '/operate/retention' },
              { text: 'Secrets', link: '/operate/secrets' },
              { text: 'Auditing', link: '/operate/auditing' },
              { text: 'Audit streaming (SIEM)', link: '/operate/audit-streaming' },
              { text: 'Upgrading', link: '/operate/upgrading' },
              { text: 'Changelog', link: '/operate/changelog' },
            ],
          },
          {
            text: 'Troubleshoot',
            collapsed: false,
            items: [
              { text: 'The server will not start', link: '/troubleshooting/server-start' },
              { text: 'Setup and licensing', link: '/troubleshooting/licence' },
              { text: 'Sign-in and access', link: '/troubleshooting/access' },
              { text: 'Slow, or out of capacity', link: '/troubleshooting/capacity' },
              { text: 'Recovery', link: '/troubleshooting/recovery' },
            ],
          },
        ],
      },
      {
        text: 'Workers',
        items: [
          { text: 'Overview', link: '/workers/' },
          { text: 'Deploy', link: '/workers/deploy' },
          { text: 'Scale', link: '/workers/scale' },
          { text: 'Manage', link: '/workers/manage' },
          { text: 'Troubleshoot', link: '/troubleshooting/workers' },
        ],
      },
      {
        text: 'Licensing',
        items: [
          { text: 'How licensing works', link: '/licensing/' },
          { text: 'Access the portal', link: '/licensing/access' },
          { text: 'Register a server', link: '/licensing/register' },
          { text: 'Manage licences and servers', link: '/licensing/manage' },
          { text: 'The trial, and older Pro keys', link: '/licensing/pro-keys' },
          { text: 'Troubleshoot', link: '/troubleshooting/licence' },
        ],
      },
      { text: 'Develop', items: develop },
      { text: 'Workflows', badge: 'Pro', items: workflows },
      {
        text: 'Guides',
        items: [
          { text: 'How-to guides', link: '/how-to/' },
          { text: 'Best practices', link: '/best-practices' },
          { text: 'Troubleshooting: find a symptom', link: '/troubleshooting/' },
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
    footer: { message: 'JoobQ Core and JoobQ Pro are MIT licensed. The JoobQUI server needs a licence.', copyright: `${companyLine} · ${legalLinks}` },
  },
})
