// The explicit mock harness retains its synthetic account flows. The shipped
// live self-hosted console never offers a local signup or password reset path.
export default defineNuxtRouteMiddleware(to => {
  if (useRuntimeConfig().public.mockMode === true) return
  if (['/signup', '/forgot', '/reset', '/verify'].includes(to.path)) return navigateTo('/login', { replace: true })
})
