#!/usr/bin/env bash
# Conformance worker for the Python SDK: `run.sh build` checks it compiles, `run.sh start` runs it (env: CONF_*).
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) python3 -m py_compile worker.py ../../../sdks/python/joobq/__init__.py ;;
  start) exec python3 -u worker.py ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
