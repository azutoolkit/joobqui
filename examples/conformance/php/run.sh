#!/usr/bin/env bash
# Conformance worker for the PHP SDK: `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) php -l worker.php >/dev/null ;;
  start) exec php worker.php ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
