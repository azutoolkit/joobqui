#!/usr/bin/env bash
# The Quickstart's first worker, Elixir: `run.sh build|start`. `worker.exs` installs `joobq_ex` from Hex, as a reader
# runs it; this copy installs the SDK of this checkout instead (`_build/worker.exs`). `build` fetches and compiles it
# into Mix.install's cache, so `start` finds it there.
set -euo pipefail
cd "$(dirname "$0")"
sdk="$(cd ../../../sdks/elixir && pwd)"
case "${1:-}" in
  build)
    mkdir -p _build
    sed "s|{:joobq_ex, \"[^\"]*\"}|{:joobq_ex, path: \"$sdk\"}|" worker.exs > _build/worker.exs
    grep -q "path: \"$sdk\"" _build/worker.exs
    mix local.hex --force --if-missing >/dev/null && mix local.rebar --force --if-missing >/dev/null
    elixir -e "$(head -n 1 _build/worker.exs)" ;;
  start) exec elixir _build/worker.exs ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
