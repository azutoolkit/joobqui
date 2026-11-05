#!/usr/bin/env bash
# Conformance worker for the Rust SDK: `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) cargo build -q ;;
  start) exec ./target/debug/joobq-conformance ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
