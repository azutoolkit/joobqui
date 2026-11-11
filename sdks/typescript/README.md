# JoobQ SDK for TypeScript / Node.js

A thin worker and producer client for the JoobQ SDK gateway of a self-hosted JoobQUI server: register jobs and
workflow blueprints, run their tasks with retries, heartbeats and graceful shutdown, and enqueue jobs (up to 500 in one
call with `enqueueMany`) or start workflows. With JoobQ Pro on the server: batches with completion callbacks (`createBatch`,
`getBatch`) and a shared sliding-window rate limit (`rateLimit`).
JoobQUI version 0.1.0; an SDK talks to a server of its own version or later.

- Requirements: Node.js 22 or newer; no runtime dependencies (Node built-ins only).
- Install: `npm install joobq`.
- Use: `import { JoobQClient, JoobQWorker } from 'joobq'` (an ES module with its type declarations).
- Connect: the server's origin and its SDK token, read by the examples from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`.
- Documentation: https://www.joobq.io/docs/develop/ (workers, jobs, workflows, the gateway contract).

This package is generated from `templates/sdks/typescript` in https://github.com/azutoolkit/joobqui by
`joobqui-selfhosted sdk:generate`: change the templates, not the generated files.

## License

MIT (see `LICENSE`).
