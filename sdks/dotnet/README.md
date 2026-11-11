# JoobQ SDK for .NET

A thin worker and producer client for the JoobQ SDK gateway of a self-hosted JoobQUI server: register jobs and
workflow blueprints, run their tasks with retries, heartbeats and graceful shutdown, and enqueue jobs (up to 500 in one
call with `EnqueueManyAsync`) or start workflows. With JoobQ Pro on the server: batches with completion callbacks (`CreateBatchAsync`,
`GetBatchAsync`) and a shared sliding-window rate limit (`RateLimitAsync`).
JoobQUI version 0.1.0; an SDK talks to a server of its own version or later.

- Requirements: .NET 8 or newer; no dependencies outside the base class library.
- Install: `dotnet add package JoobQ`.
- Use: the namespace `JoobQ`.
- Connect: the server's origin and its SDK token, read by the examples from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`.
- Documentation: https://www.joobq.io/docs/develop/ (workers, jobs, workflows, the gateway contract).

This package is generated from `templates/sdks/dotnet` in https://github.com/azutoolkit/joobqui by
`joobqui-selfhosted sdk:generate`: change the templates, not the generated files.

## License

MIT (see `LICENSE`).
