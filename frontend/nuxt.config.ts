import tailwindcss from '@tailwindcss/vite'
import { fileURLToPath } from 'node:url'

const controlPlane = process.env.NUXT_CONTROL_PLANE === 'true'
const root = fileURLToPath(new URL('.', import.meta.url))
// The JoobQ mark (website/public/favicon.svg, components/common/JoobQBrandMark.vue) as the tab icon of both consoles.
// Inline, so it needs no public file and works under any base URL.
const favicon = `data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect width="32" height="32" rx="7" fill="#11161F"/><rect x="0.5" y="0.5" width="31" height="31" rx="6.5" fill="none" stroke="#2D3642"/><path d="M8 11h10M8 16h16M8 21h7" stroke="#19CEC6" stroke-width="2.5" stroke-linecap="round"/><circle cx="22" cy="21" r="2.5" fill="#E8EBF1"/></svg>')}`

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
  app: {
    baseURL: process.env.NUXT_APP_BASE_URL || '/',
    head: {
      htmlAttrs: { lang: 'en' },
      title: 'JoobQ Console',
      meta: [{ name: 'viewport', content: 'width=device-width, initial-scale=1' }],
      link: [{ rel: 'icon', type: 'image/svg+xml', href: favicon }],
    },
  },
  runtimeConfig: {
    // Server only: where /api/v1 is proxied to in live mode.
    ...(controlPlane ? {} : { joobqUpstream: 'http://localhost:8080' }),
    // salesUrl: the console's "Contact sales" link for tiers without a Stripe price (NUXT_PUBLIC_SALES_URL).
    public: controlPlane ? { controlPlane: true, mockMode: false, apiBase: '', salesUrl: 'mailto:sales@joobq.io' } : {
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
