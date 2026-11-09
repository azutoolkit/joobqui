package main

import (
	"context"
	"errors"
	"fmt"
	"math/rand"
	"os"
	"os/signal"
	"syscall"
	"time"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

// LogisticsApp simulates a Go microservice container holding carrier clients and warehouse routing state.
type LogisticsApp struct {
	ServiceName string
	Region      string
	Carriers    []string
}

func (a *LogisticsApp) AllocateShipment(orderID, warehouse string, simulateFault bool) (map[string]any, error) {
	time.Sleep(time.Duration(20+rand.Intn(35)) * time.Millisecond)
	if simulateFault {
		return nil, errors.New("carrier API 503 Service Unavailable: DHL Express manifest endpoint timed out")
	}
	carrier := a.Carriers[rand.Intn(len(a.Carriers))]
	return map[string]any{
		"tracking_number": fmt.Sprintf("1Z%d", 10000000+rand.Intn(89999999)),
		"carrier":         carrier,
		"warehouse":       warehouse,
		"order_id":        orderID,
		"dispatched_at":   time.Now().UTC().Format(time.RFC3339),
	}, nil
}

// 1. Declarative Job Definition (mirrors JoobQ::Job)
var AllocateWarehouseShipmentJob = joobq.DefineJob[*LogisticsApp](
	"AllocateWarehouseShipmentJob",
	joobq.JobOptions{
		Queue:   "fulfillment-go",
		Retries: 3,
	},
	func(data map[string]any, ec *joobq.ExecutionContext[*LogisticsApp]) (any, error) {
		orderID, _ := data["order_id"].(string)
		if orderID == "" {
			orderID = "ord_go_100"
		}
		warehouse, _ := data["warehouse"].(string)
		if warehouse == "" {
			warehouse = "us-east-nj"
		}
		simulateFault, _ := data["simulate_carrier_fault"].(bool)

		manifest, err := ec.App.AllocateShipment(orderID, warehouse, simulateFault)
		if err != nil {
			return nil, err
		}

		_, _ = ec.EnqueueJob(joobq.EnqueueJobInput{
			Queue:   "crm-ruby",
			JobType: "TransactionalEmailJob",
			Payload: map[string]any{
				"template":        "shipment_dispatched",
				"order_id":        orderID,
				"tracking_number": manifest["tracking_number"],
				"carrier":         manifest["carrier"],
			},
		})
		return manifest, nil
	},
)

// 2. Declarative Workflow Definition (mirrors JoobQPro::Workflows::DSL)
var InternationalCustomsWorkflow = joobq.Workflow[*LogisticsApp]("InternationalCustomsWorkflow", joobq.WorkflowOptions{
	Version:   1,
	TimeoutMs: 900000,
	TaskQueue: "fulfillment-go",
}).
	Step(
		"validate-hs-tariff-codes",
		func(in map[string]any, ec *joobq.ExecutionContext[*LogisticsApp]) (any, error) {
			return map[string]any{"hs_code": "8471.30.01", "duty_status": "cleared"}, nil
		},
		joobq.WithInput[*LogisticsApp](map[string]any{"order_id": joobq.Input("order_id")}),
		joobq.WithRetry[*LogisticsApp](joobq.RetryPolicy(3, 500, 2.0, 10000)),
	).
	Step(
		"book-air-waybill",
		func(in map[string]any, ec *joobq.ExecutionContext[*LogisticsApp]) (any, error) {
			orderID := fmt.Sprint(in["order_id"])
			return ec.App.AllocateShipment(orderID, "eu-central-fra", false)
		},
		joobq.WithInput[*LogisticsApp](map[string]any{
			"order_id": joobq.Input("order_id"),
			"hs_code":  joobq.Output("validate-hs-tariff-codes", "hs_code"),
		}),
	)

func main() {
	gatewayURL := os.Getenv("JOOBQ_GATEWAY_URL")
	if gatewayURL == "" {
		gatewayURL = "http://127.0.0.1:8080"
	}
	sdkToken := os.Getenv("JOOBQUI_SDK_TOKEN")
	if sdkToken == "" {
		sdkToken = "demo-polyglot-sdk-token"
	}
	workerID := os.Getenv("JOOBQ_WORKER_ID")
	if workerID == "" {
		workerID = fmt.Sprintf("go-logistics-%d", os.Getpid())
	}

	app := &LogisticsApp{
		ServiceName: "logistics-fulfillment-service",
		Region:      "us-east-1",
		Carriers:    []string{"FedEx-Priority", "UPS-Air", "DHL-Express"},
	}

	client := joobq.NewClient(gatewayURL, sdkToken)
	client.ServiceName = app.ServiceName
	client.ContextProvider = func(ctx context.Context) map[string]any {
		return map[string]any{
			"origin_service": app.ServiceName,
			"region":         app.Region,
		}
	}

	worker := joobq.NewWorker[*LogisticsApp](client, workerID, []string{"fulfillment-go"}, app)
	worker.RegisterJob(AllocateWarehouseShipmentJob).RegisterWorkflow(InternationalCustomsWorkflow)

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	fmt.Printf("[go] Starting %s worker=%s queues=%v\n", app.ServiceName, workerID, worker.TaskQueues)
	// This app drives the poll loop itself, so it sends the workflow's blueprint itself too (worker.Run would): a
	// workflow nobody registered cannot be started.
	if _, err := client.RegisterBlueprint(ctx, "InternationalCustomsWorkflow", InternationalCustomsWorkflow.ToBlueprint(), workerID); err != nil {
		fmt.Fprintf(os.Stderr, "joobq: blueprint of InternationalCustomsWorkflow refused: %v\n", err)
	}
	_ = client.RegisterWorker(ctx, workerID, worker.TaskQueues, 6)

	lastReg := time.Now()
	for {
		select {
		case <-ctx.Done():
			return
		default:
		}
		if time.Since(lastReg) > 10*time.Second {
			_ = client.RegisterWorker(ctx, workerID, worker.TaskQueues, 6)
			lastReg = time.Now()
		}
		tasks, err := client.PollTasks(ctx, workerID, worker.TaskQueues, 4, 0)
		if err != nil || len(tasks) == 0 {
			time.Sleep(350 * time.Millisecond)
			continue
		}
		for _, task := range tasks {
			_ = worker.ProcessTask(ctx, task)
		}
	}
}
