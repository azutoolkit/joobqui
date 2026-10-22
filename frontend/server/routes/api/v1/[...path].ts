/**
 * Dev/node-server proxy: the browser talks to its own origin and Nitro forwards
 * /api/v1 to the joobqui backend, cookies and mutation header included.
 * (When joobqui serves the built console itself this route is not used.)
 */
export default defineEventHandler((event) => {
  const { joobqUpstream } = useRuntimeConfig(event)
  const target = `${String(joobqUpstream).replace(/\/$/, '')}${event.path}`
  return proxyRequest(event, target, { headers: { 'x-forwarded-host': getRequestHost(event) } })
})
