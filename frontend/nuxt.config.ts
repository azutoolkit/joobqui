import tailwindcss from '@tailwindcss/vite'
import { fileURLToPath } from 'node:url'

const controlPlane = process.env.NUXT_CONTROL_PLANE === 'true'
const root = fileURLToPath(new URL('.', import.meta.url))
const operationPages = ['queues', 'jobs', 'dlq', 'workers', 'workflows', 'workflow-builds', 'workflow-schedules', 'workflow-archive', 'schedules', 'alerts']

export default defineNuxtConfig({
  srcDir: controlPlane ? 'console' : '.',
  alias: { '~': root, '@': root },
  compatibilityDate: '2025-07-15',
  // Both consoles initialize session/API drivers in browser-only plugins.
  ssr: false,
  devtools: { enabled: false },
  modules: ['@pinia/nuxt', '@vueuse/nuxt', '@nuxtjs/color-mode', 'shadcn-nuxt'],
  css: controlPlane ? [`${root}console/assets/main.css`, `${root}console/assets/operations.css`] : ['~/assets/css/main.css'],
  components: [...(controlPlane ? [{ path: `${root}console/components`, pathPrefix: false }] : []), { path: `${root}components`, pathPrefix: false, ignore: ['ui/**'] }],
  imports: { dirs: [...(controlPlane ? ['composables', 'utils'] : []), `${root}composables`, `${root}stores`, `${root}utils`] },
  vite: {
    plugins: [tailwindcss()],
    optimizeDeps: { include: ['@vue-flow/background', '@vue-flow/controls', '@vue-flow/core', '@vue-flow/minimap', 'chart.js', 'chartjs-adapter-date-fns', 'class-variance-authority', 'clsx', 'lucide-vue-next', 'reka-ui', 'tailwind-merge', 'vue-chartjs', 'vue-sonner'] },
  },
  colorMode: { preference: 'dark', fallback: 'dark', classSuffix: '' },
  shadcn: { prefix: '', componentDir: `${root}components/ui` },
  hooks: {
    'pages:extend'(pages) {
      if (!controlPlane) return
      for (const resource of operationPages) {
        const page = pages.find(item => item.path === `/${resource}`)
        if (page) page.meta = { ...page.meta, operationsResource: resource }
      }
      for (const [resource, parameter] of [['queues', 'name'], ['jobs', 'jid'], ['workflows', 'id'], ['workflow-archive', 'id']]) {
        pages.push({ name: `operations-${resource}-detail`, path: `/${resource}/:${parameter}()`, file: `${root}pages/${resource}/[${parameter}].vue`, meta: { operations: true } })
      }
      pages.push({ name: 'environment-overview', path: '/overview', file: `${root}pages/index.vue`, meta: { operations: true } })
      pages.push({ name: 'environment-settings', path: '/environment-settings', file: `${root}pages/settings.vue`, meta: { operations: true } })
    },
  },
  app: {
    baseURL: process.env.NUXT_APP_BASE_URL || '/',
    head: {
      htmlAttrs: { lang: 'en' },
      title: 'JoobQ Console',
      meta: [{ name: 'viewport', content: 'width=device-width, initial-scale=1' }],
    },
  },
  runtimeConfig: {
    // Server only: where /api/v1 is proxied to in live mode.
    ...(controlPlane ? {} : { joobqUpstream: 'http://localhost:8080' }),
    public: controlPlane ? { controlPlane: true, mockMode: false, apiBase: '' } : {
      controlPlane: false,
      // true = built-in synthetic data, no backend needed (NUXT_PUBLIC_MOCK_MODE)
      mockMode: true,
      // Share of mock commands that fail on purpose, to show optimistic updates rolling back (NUXT_PUBLIC_MOCK_FAILURE_RATE)
      mockFailureRate: 0.03,
      // Role of the mock user: viewer | operator | admin; ?role=viewer on the URL overrides it (NUXT_PUBLIC_MOCK_ROLE)
      mockRole: 'admin',
      // '' = same origin as the console (served by joobqui, or proxied by Nitro)
      apiBase: '',
    },
  },
  typescript: {
    strict: true,
    tsConfig: { compilerOptions: { noUncheckedIndexedAccess: true, exactOptionalPropertyTypes: false } },
  },
  // The export links (`/api/v1/export/...`) are served by joobqui, not prerendered: the crawler must not follow them.
  nitro: { compressPublicAssets: true, prerender: { ignore: ['/api/'] } },
})
