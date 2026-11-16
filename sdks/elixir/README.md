# JoobQ SDK for Elixir

A thin producer client for the JoobQ SDK gateway of a self-hosted JoobQUI server: enqueue jobs now, later or at a
given time, with deadlines, idempotency keys and fields the gateway seals, one at a time (`JoobQ.enqueue/4`,
`enqueue_async/4`) or up to 500 in one call (`enqueue_many/2`). The worker loop and workflows come in a
later release of this package.
JoobQUI version 0.1.1; an SDK talks to a server of its own version or later.

- Requirements: Elixir 1.16 or newer; depends on `finch`, `jason` and `telemetry`.
- Install: `{:joobq_ex, "~> 0.1.1"}` in `mix.exs`.
- Use: the module `JoobQ`.
- Connect: the server's origin and its SDK token, read by the examples from `JOOBQ_GATEWAY_URL` and `JOOBQ_SDK_TOKEN`.
- Documentation: https://www.joobq.io/docs/develop/ (workers, jobs, workflows, the gateway contract).

More about JoobQ: https://www.joobq.io

## License

MIT (see `LICENSE`).
