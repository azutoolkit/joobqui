package main

import (
	"context"
	"fmt"
	"log"
	"os"

	joobq "github.com/azutoolkit/joobq-sdk-go"
)

func main() {
	welcomeEmail := joobq.DefineJob("welcome.email", joobq.JobOptions{Queue: "default"},
		func(payload map[string]any, ec *joobq.ExecutionContext) (any, error) {
			fmt.Println("Welcome email sent to", payload["to"])
			return map[string]any{"sent_to": payload["to"]}, nil
		})

	client := joobq.NewClient(os.Getenv("JOOBQ_GATEWAY_URL"), os.Getenv("JOOBQ_SDK_TOKEN"))
	worker := joobq.NewWorker(client, "welcome-worker-1", []string{"default"})
	worker.RegisterJob(welcomeEmail)
	if err := worker.Run(context.Background()); err != nil {
		log.Fatal(err)
	}
}
