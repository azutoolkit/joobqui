#!/usr/bin/env bash
# Conformance worker for the Ruby SDK: `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) ruby -c worker.rb >/dev/null ;;
  start) exec ruby worker.rb ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
