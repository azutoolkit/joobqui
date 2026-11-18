# The Elixir conformance worker (script/sdk-conformance): a mix project on the SDK of this checkout.
defmodule Conformance.MixProject do
  use Mix.Project

  def project do
    [
      app: :conformance,
      version: "0.1.0",
      elixir: "~> 1.16",
      # A permanent application takes the VM down with it: when the SDK gives up on a gateway that refuses it (426), the
      # process exits non-zero instead of idling (the sdk_too_old scenario).
      start_permanent: true,
      # The whole worker is one file, as in the other languages (the documentation's snippets come from it).
      elixirc_paths: ["worker.ex"],
      deps: [{:joobq_ex, path: "../../../sdks/elixir"}]
    ]
  end

  # The worker runs in the application's supervision tree: on SIGTERM the VM stops the application, so the worker
  # drains and deregisters before the process exits.
  def application, do: [mod: {Conformance.Application, []}, extra_applications: [:crypto, :logger]]
end
