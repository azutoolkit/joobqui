#!/usr/bin/env bash
# The Quickstart's first worker, .NET: `run.sh build|start`. The project compiles the SDK file of this checkout.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) dotnet build -nologo -v q -c Debug -o out ;;
  start) exec dotnet out/first-worker.dll ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
