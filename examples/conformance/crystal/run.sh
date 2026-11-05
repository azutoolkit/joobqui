#!/usr/bin/env bash
# The Crystal reference worker (native JoobQ and JoobQ Pro): `run.sh build|start|produce TYPE JSON MAX_RETRIES`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/../../.."
case "${1:-}" in
  build) crystal build --no-debug "$here/worker.cr" -o "$here/conformance-worker" ;;
  start) exec "$here/conformance-worker" ;;
  produce) shift; exec "$here/conformance-worker" produce "$@" ;;
  *) echo "usage: run.sh build|start|produce" >&2; exit 2 ;;
esac
