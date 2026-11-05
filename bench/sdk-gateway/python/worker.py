"""Benchmark worker for script/sdk-gateway-bench: one no-op job on BENCH_QUEUE, through the Python SDK."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "..", "sdks", "python"))

from joobq import JoobQClient, JoobQWorker, job  # noqa: E402

QUEUE = os.environ["BENCH_QUEUE"]


@job("bench.noop", queue=QUEUE, retries=0)
def noop(payload, ctx):
    return None


def main():
    client = JoobQClient(os.environ["JOOBQ_GATEWAY_URL"], os.environ["JOOBQUI_SDK_TOKEN"])
    worker = JoobQWorker(client, os.environ["BENCH_WORKER_ID"], [QUEUE],
                         concurrency=int(os.environ.get("BENCH_CONCURRENCY", "8")), service_name="sdk-gateway-bench")
    worker.register_job(noop)
    worker.start()


if __name__ == "__main__":
    main()
