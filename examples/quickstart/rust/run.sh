#!/usr/bin/env bash
# The Quickstart's first worker, Rust: `run.sh build|start`. Cargo.toml takes the SDK from this checkout.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) cargo build -q ;;
  start) exec ./target/debug/joobq-first-worker ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
