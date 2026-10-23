import { isPublicPath } from '~/utils/publicPaths'

/** An account whose role must have two-factor authentication can do nothing else until it has set it up. The server enforces it; this is the way to the page. */
export default defineNuxtRouteMiddleware((to) => {
  const ui = useUiStore()
  if (ui.mfaEnrolling && to.path !== '/security' && !isPublicPath(to.path)) return navigateTo('/security')
})
