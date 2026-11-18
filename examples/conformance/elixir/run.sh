#!/usr/bin/env bash
# Conformance worker for the Elixir SDK: `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) mix local.hex --force --if-missing >/dev/null && mix local.rebar --force --if-missing >/dev/null &&
    mix deps.get >/dev/null && mix compile --warnings-as-errors ;;
  start) export ERL_CRASH_DUMP_SECONDS=0; exec mix run --no-halt --no-compile ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
