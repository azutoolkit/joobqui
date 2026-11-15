#!/usr/bin/env bash
# The Quickstart's first worker, Python: `run.sh build|start`. `joobq` is the SDK of this checkout.
set -euo pipefail
cd "$(dirname "$0")"
export PYTHONPATH="../../../sdks/python${PYTHONPATH:+:$PYTHONPATH}"
case "${1:-}" in
  build) python3 -m py_compile worker.py ;;
  start) exec python3 -u worker.py ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
