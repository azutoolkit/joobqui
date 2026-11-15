#!/usr/bin/env bash
# The Quickstart's first worker, TypeScript (Node 22, type stripping): `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) node --check worker.ts ;;
  start) exec node --import ./sdk-from-checkout.mjs worker.ts ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
