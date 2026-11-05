// Benchmark worker for script/sdk-gateway-bench: one no-op job on BENCH_QUEUE, through the TypeScript SDK.
import { JoobQClient, JoobQWorker, defineJob } from '../../../sdks/typescript/src/index.ts'

const queue = process.env.BENCH_QUEUE as string
const noop = defineJob<object>({ name: 'bench.noop', queue, retries: 0, perform: async () => null })
const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL as string, process.env.JOOBQUI_SDK_TOKEN as string)
const worker = new JoobQWorker<object>(client, {
  workerId: process.env.BENCH_WORKER_ID as string, taskQueues: [queue], app: {},
  concurrency: Number(process.env.BENCH_CONCURRENCY ?? 8), serviceName: 'sdk-gateway-bench',
} as any)
worker.registerJob(noop)
await worker.start()
process.exit(0)
