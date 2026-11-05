#!/usr/bin/env bash
# Conformance worker for the Java SDK (plain javac, no dependencies): `run.sh build|start`.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) rm -rf classes && javac -d classes ../../../sdks/java/src/main/java/io/joobq/JoobQClient.java Worker.java ;;
  start) exec java -cp classes Worker ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
