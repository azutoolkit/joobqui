#!/usr/bin/env bash
# Conformance worker for the Go SDK: `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) go build -o conformance-worker . ;;
  start) exec ./conformance-worker ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
