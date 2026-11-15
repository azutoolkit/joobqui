#!/usr/bin/env bash
# The Quickstart's first worker, Go: `run.sh build|start`. go.mod points the SDK's module at this checkout.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) go build -o first-worker . ;;
  start) exec ./first-worker ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
