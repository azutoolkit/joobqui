import tailwindcss from '@tailwindcss/vite'

const controlPlane = process.env.NUXT_CONTROL_PLANE === 'true'
// Server-side development proxy only; never exposed in browser runtime config.
const controlPlaneUpstream = (process.env.JOOBQUI_DEV_API_UPSTREAM || 'http://127.0.0.1:4000').replace(/\/$/, '')

export default defineNuxtConfig({
  srcDir: controlPlane ? 'console' : '.',
  compatibilityDate: '2025-07-15',
  ssr: !controlPlane,
  devtools: { enabled: false },
  modules: controlPlane ? ['@nuxtjs/color-mode'] : ['@pinia/nuxt', '@vueuse/nuxt', '@nuxtjs/color-mode', 'shadcn-nuxt'],
  css: controlPlane ? ['~/assets/main.css'] : ['~/assets/css/main.css'],
  components: [{ path: '~/components', pathPrefix: false, ignore: ['ui/**'] }],
  vite: { plugins: [tailwindcss()] },
  colorMode: { preference: 'dark', fallback: 'dark', classSuffix: '' },
  ...(controlPlane ? {} : { shadcn: { prefix: '', componentDir: './components/ui' } }),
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
    public: controlPlane ? {} : {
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
  nitro: {
    compressPublicAssets: true, prerender: { ignore: ['/api/'] },
    ...(controlPlane ? { devProxy: {
      '/v1/': { target: `${controlPlaneUpstream}/v1/`, changeOrigin: true },
      '/auth/': { target: `${controlPlaneUpstream}/auth/`, changeOrigin: true },
    } } : {}),
  },
})
