// Loaded by run.sh before worker.ts: `joobq` is the SDK of this checkout (sdks/typescript), not an installed package.
import { registerHooks } from 'node:module'

const sdk = new URL('../../../sdks/typescript/src/index.ts', import.meta.url).href
registerHooks({
  resolve: (specifier, context, next) => (specifier === 'joobq' ? { url: sdk, shortCircuit: true } : next(specifier, context)),
})
