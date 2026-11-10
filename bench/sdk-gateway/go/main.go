// Benchmark worker for script/sdk-gateway-bench: one no-op job on BENCH_QUEUE, through the Go SDK.
package main

import (
	"context"
	"fmt"
	"os"
	"strconv"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

func main() {
	queue := os.Getenv("BENCH_QUEUE")
	noop := joobq.DefineJob("bench.noop", joobq.JobOptions{Queue: queue},
		func(map[string]any, *joobq.ExecutionContext) (any, error) { return nil, nil })
	client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQUI_SDK_TOKEN"))
	client.ServiceName = "sdk-gateway-bench"
	worker := joobq.NewWorker(client, os.Getenv("BENCH_WORKER_ID"), []string{queue})
	worker.Concurrency = 8
	if n, err := strconv.Atoi(os.Getenv("BENCH_CONCURRENCY")); err == nil {
		worker.Concurrency = n
	}
	worker.RegisterJob(noop)
	if err := worker.Run(context.Background()); err != nil {
		fmt.Fprintln(os.Stderr, err)
	}
}
