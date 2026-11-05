#!/usr/bin/env bash
# Conformance worker for the TypeScript SDK (Node 22, type stripping): `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) node --check worker.ts ;;
  start) exec node worker.ts ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
