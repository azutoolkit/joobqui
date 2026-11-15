#!/usr/bin/env bash
# The Quickstart's first worker, Java (plain javac, no dependencies): `run.sh build|start`. The SDK is one source file,
# compiled with the worker.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  build) rm -rf classes && javac -d classes ../../../sdks/java/src/main/java/io/joobq/JoobQClient.java WelcomeWorker.java ;;
  start) exec java -cp classes WelcomeWorker ;;
  *) echo "usage: run.sh build|start" >&2; exit 2 ;;
esac
