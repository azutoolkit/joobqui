#!/usr/bin/env bash
# Conformance worker for the .NET SDK: `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) dotnet build -nologo -v q -c Debug -o out ;;
  start) exec dotnet out/conformance-worker.dll ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
