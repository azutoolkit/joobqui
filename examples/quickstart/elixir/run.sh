#!/usr/bin/env bash
# The Quickstart's first worker, Elixir: `run.sh build|start`. `worker.exs` installs `joobq_ex` from the joobqui
# repository at a release tag (from Hex after its first release), as a reader runs it; this copy installs the SDK of
# this checkout instead (`_build/worker.exs`, its first line replaced). `build` fetches and compiles it into
# Mix.install's cache, so `start` finds it there.
set -euo pipefail
cd "$(dirname "$0")"
sdk="$(cd ../../../sdks/elixir && pwd)"
case "${1:-}" in
  build)
    mkdir -p _build
    head -n 1 worker.exs | grep -q '^Mix.install(\[{:joobq_ex, ' || { echo "worker.exs: line 1 is not its Mix.install" >&2; exit 1; }
    # The path as an Elixir string (\ and " escaped), then as a sed replacement (\ & | escaped).
    literal=$(printf '%s' "$sdk" | sed 's/[\\"]/\\&/g')
    replacement=$(printf '%s' "Mix.install([{:joobq_ex, path: \"$literal\"}])" | sed 's/[\\&|]/\\&/g')
    sed "1s|.*|$replacement|" worker.exs > _build/worker.exs
    mix local.hex --force --if-missing >/dev/null && mix local.rebar --force --if-missing >/dev/null
    elixir -e "$(head -n 1 _build/worker.exs)" ;;
  start) exec elixir _build/worker.exs ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
