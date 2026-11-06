import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';
import { unified } from '@astrojs/markdown-remark';

// Deployment target. Render (render.yaml) serves the site from the domain root;
// set BASE_PATH only when hosting under a sub-path (e.g. GitHub Pages: /joobqui).
const site = process.env.SITE_URL ?? 'https://joobq-website.onrender.com';
const base = process.env.BASE_PATH ?? '/';

// Docs pages link to each other as "/docs/...": prefix those links with the base path.
function rehypeBaseLinks() {
  const prefix = base.replace(/\/$/, '');
  const walk = (node) => {
    if (node.type === 'element' && node.tagName === 'a') {
      const href = node.properties?.href;
      if (typeof href === 'string' && href.startsWith('/') && !href.startsWith('//')) {
        node.properties.href = `${prefix}${href}`;
      }
    }
    node.children?.forEach(walk);
  };
  return (tree) => walk(tree);
}

export default defineConfig({
  site,
  base,
  output: 'static',
  trailingSlash: 'ignore',
  // Old URLs (see MAINTAINING.md, "Docs"): the hand-written docs that the catalog's pages replaced, then the book's.
  redirects: {
    '/docs/tutorials/first-10-minutes': '/docs/tutorials/01-first-10-minutes',
    '/docs/tutorials/first-durable-workflow': '/docs/tutorials/02-your-first-durable-workflow',
    '/docs/tutorials/schedules-and-alerts': '/docs/tutorials/03-schedules-and-alerts',
    '/docs/how-to/seal-sensitive-payloads': '/docs/how-to/seal-sensitive-job-payloads',
    '/docs/reference/cli-and-worker-sdk': '/docs/reference/worker-sdk',
    '/docs/reference/console-rbac-matrix': '/docs/reference/console-and-rbac-matrix',
    '/docs/reference/rest-api-webhooks-and-metrics': '/docs/reference/api-and-webhooks',
    '/docs/explanation/security-audit-and-payload-redaction': '/docs/explanation/security-audit-and-redaction',
    '/docs/explanation/workflows-event-history-and-sagas': '/docs/explanation/durable-workflows',
    // The JoobQ book's pages before its Diátaxis sections (azutoolkit/joobq docs/, GitBook paths), so a link written
    // against the old book still lands on the page.
    '/docs/best-practices': '/docs/explanation/application-architecture',
    '/docs/best-practices/architecture': '/docs/explanation/application-architecture',
    '/docs/best-practices/idempotency': '/docs/how-to/write-idempotent-jobs',
    '/docs/best-practices/performance': '/docs/how-to/measure-performance',
    '/docs/best-practices/recovery': '/docs/how-to/recover-and-migrate',
    '/docs/best-practices/troubleshooting': '/docs/how-to/troubleshoot',
    '/docs/configuration': '/docs/reference/configuration',
    '/docs/configuration/access': '/docs/how-to/secure-management-access',
    '/docs/configuration/concurrency': '/docs/how-to/tune-concurrency-and-shutdown',
    '/docs/configuration/redis': '/docs/how-to/connect-to-redis',
    '/docs/core': '/docs/explanation/job-lifecycle',
    '/docs/core/delivery': '/docs/explanation/delivery',
    '/docs/core/queues-workers': '/docs/explanation/queues-and-workers',
    '/docs/core/retries-dlq': '/docs/explanation/retries-and-dead-letters',
    '/docs/core/scheduling': '/docs/explanation/delayed-and-recurring-jobs',
    '/docs/design-patterns': '/docs/explanation/application-architecture',
    '/docs/design-patterns/fan-out-and-join': '/docs/how-to/fan-out-and-join',
    '/docs/design-patterns/sagas': '/docs/how-to/sagas-and-compensation',
    '/docs/design-patterns/thin-jobs': '/docs/how-to/thin-jobs',
    '/docs/design-patterns/transactional-outbox': '/docs/how-to/transactional-outbox',
    '/docs/guides': '/docs/how-to',
    '/docs/guides/clients': '/docs/how-to/use-clients-and-producers',
    '/docs/guides/configuration': '/docs/how-to/configure-an-application',
    '/docs/guides/handle-failures': '/docs/how-to/handle-failures',
    '/docs/guides/jobs': '/docs/how-to/write-and-enqueue-jobs',
    '/docs/guides/queues': '/docs/how-to/configure-queues',
    '/docs/guides/scheduling': '/docs/how-to/schedule-jobs',
    '/docs/guides/test-workflows': '/docs/how-to/test-workflows',
    '/docs/guides/wait-for-approval': '/docs/how-to/wait-for-approval',
    '/docs/guides/workers': '/docs/how-to/run-workers',
    '/docs/guides/workflows': '/docs/how-to/build-and-run-workflows',
    '/docs/introduction/adding-pro': '/docs/how-to/add-pro',
    '/docs/introduction/compatibility': '/docs/reference/compatibility',
    '/docs/joobq-cloud': '/docs/explanation/application-architecture',
    '/docs/joobq-cloud/kubernetes': '/docs/how-to/deploy-on-kubernetes',
    '/docs/joobq-cloud/prepare-your-application': '/docs/how-to/prepare-a-cloud-deployment',
    '/docs/pro': '/docs/explanation/pro-features',
    '/docs/pro/coordination': '/docs/explanation/distributed-coordination',
    '/docs/pro/management': '/docs/reference/azu-cli-and-terminal',
    '/docs/pro/observability': '/docs/explanation/metrics-and-observability',
    '/docs/pro/workflow-dsl': '/docs/tutorials/parallel-workflow-dsl',
    '/docs/pro/workflow-dsl/lifecycle': '/docs/reference/workflow-lifecycle-controls',
    '/docs/pro/workflow-dsl/migration': '/docs/how-to/migrate-to-the-workflow-dsl',
    '/docs/pro/workflow-dsl/reference': '/docs/reference/workflow-dsl',
    '/docs/pro/workflows': '/docs/explanation/durable-workflows',
    '/docs/production-deployment': '/docs/explanation/application-architecture',
    '/docs/production-deployment/deploy-workers': '/docs/how-to/deploy-workers',
    '/docs/production-deployment/operate-and-upgrade': '/docs/how-to/operate-and-upgrade',
    '/docs/production-deployment/redis-and-recovery': '/docs/how-to/redis-and-recovery',
    '/docs/quick-start': '/docs/tutorials/first-background-job',
    '/docs/quick-start/azu-application': '/docs/how-to/use-joobq-in-azu',
    '/docs/quick-start/first-workflow': '/docs/tutorials/first-pro-workflow',
    '/docs/introduction': '/docs',
    // Pages folded into others by the explanation rewrite.
    '/docs/explanation/reliability-practices': '/docs/explanation/application-architecture',
    '/docs/explanation/choosing-a-pattern': '/docs/explanation/application-architecture',
    '/docs/explanation/production-deployment': '/docs/explanation/application-architecture',
    '/docs/explanation/cloud-topologies': '/docs/explanation/application-architecture',
    '/docs/explanation/architecture-and-deployment-models': '/docs/explanation/application-architecture',
    '/docs/explanation/workflow-execution-and-sagas': '/docs/explanation/durable-workflows',
  },
  markdown: {
    // The unified (remark/rehype) processor, for the rehype plugin above; Astro 7's default processor runs no plugins.
    processor: unified({ rehypePlugins: [rehypeBaseLinks] }),
    shikiConfig: {
      // Both themes are emitted as CSS variables; global.css picks one from data-theme.
      themes: { light: 'github-light', dark: 'github-dark-dimmed' },
      defaultColor: false,
      wrap: false,
    },
  },
  vite: {
    plugins: [tailwindcss()],
  },
});
