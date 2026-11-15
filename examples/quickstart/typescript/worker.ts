import { JoobQClient, JoobQWorker, defineJob } from 'joobq'

const welcomeEmail = defineJob({
  name: 'welcome.email',
  queue: 'default',
  perform: async (payload) => {
    console.log(`Welcome email sent to ${payload.to}`)
    return { sent_to: payload.to }
  },
})

const client = new JoobQClient(process.env.JOOBQ_GATEWAY_URL!, process.env.JOOBQ_SDK_TOKEN!)
const worker = new JoobQWorker(client, { workerId: 'welcome-worker-1', taskQueues: ['default'] })
worker.registerJob(welcomeEmail)
await worker.start()
