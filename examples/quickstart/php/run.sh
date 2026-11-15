#!/usr/bin/env bash
# The Quickstart's first worker, PHP: `run.sh build|start`. The include path leads to the SDK file of this checkout,
# where a reader has a copy of it beside worker.php.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) php -l worker.php >/dev/null ;;
  start) exec php -d include_path=../../../sdks/php/src worker.php ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
