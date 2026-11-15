#!/usr/bin/env bash
# The Quickstart's first worker, Ruby: `run.sh build|start`. `joobq` is the SDK of this checkout; output is not
# buffered, so the line the handler prints is seen when it runs.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) ruby -c worker.rb >/dev/null ;;
  start) exec ruby -I ../../../sdks/ruby/lib -e '$stdout.sync = true; load "./worker.rb"' ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
