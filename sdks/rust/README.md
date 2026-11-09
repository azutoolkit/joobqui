# JoobQ SDK for Rust

A thin worker and producer client for the JoobQ SDK gateway of a self-hosted JoobQUI server: register jobs and
workflow blueprints, run their tasks with retries, heartbeats and graceful shutdown, and enqueue jobs or start workflows.
JoobQUI version 0.1.0; an SDK talks to a server of its own version or later.

- Requirements: Rust 2021 edition; ureq (rustls), serde, serde_json and signal-hook.
- Use: the crate `joobq`.
- Connect: the server's origin and its SDK token, read by the examples from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`.
- Documentation: https://www.joobq.io/docs/develop/ (workers, jobs, workflows, the gateway contract).

This package is generated from `templates/sdks/rust` in https://github.com/azutoolkit/joobqui by
`joobqui-selfhosted sdk:generate`: change the templates, not the generated files.

## License

MIT (see `LICENSE`).
