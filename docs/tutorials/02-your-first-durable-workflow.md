---
description: >-
  Build a Pro workflow that waits for an approval signal, a checkout saga that
  undoes its reservation when payment fails, and inspect both runs in JoobQUI.
icon: diagram-project
---

# Build a durable workflow and saga

*Tutorial · Pro · JoobQUI*

You will run a workflow that waits for an `approve` signal, run a checkout whose failed payment releases its inventory reservation, and look at both runs in JoobQUI. You need the `order_workflow` project from [Your first Pro workflow](https://joobq-website.onrender.com/docs/tutorials/first-pro-workflow) and a self-hosted JoobQUI with the URL of its Redis.

{% stepper %}
{% step %}
## Write a workflow that waits for a signal

Create `src/approval.cr`:

{% code title="src/approval.cr" %}
```crystal
require "joobq_pro"
include JoobQPro::Workflows::DSL

struct ReviewInput
  include JSON::Serializable
  getter order_id : Int64
  getter approved : Bool
end

class CompleteApprovedOrder
  def perform(input : ReviewInput, context : JoobQPro::Workflows::ActivityContext) : String
    raise JoobQPro::Workflows::NonRetryableError.new("Order rejected") unless input.approved
    "Approved order #{input.order_id}"
  end
end

OrderReview = workflow "order-review", timeout: 1.minute do
  wait_for :approval, signal: :approve, timeout: 30.seconds
  step :complete, CompleteApprovedOrder,
    input: {order_id: input(:order_id), approved: output(:approval, :approved)}
  query :approval, output(:approval)
end

JoobQ.configure { |config| config.rest_api_enabled = false }
worker = JoobQPro::Workflows::Worker.new(activity_workers: 1, orchestrators: 1, scheduler: false)
begin
  worker.register(OrderReview).start
  id = worker.client.start("order-review", {order_id: 42_i64})
  raise "Signal was not accepted" unless worker.client.signal(id, "approve", {approved: true})
  result = worker.client.result(id, timeout: 10.seconds)
  raise "Unexpected result" unless result["complete"].as_s == "Approved order 42"
  raise "Approval missing" unless worker.client.query(id, "approval")["approved"].as_bool
  puts result["complete"].as_s
ensure
  JoobQPro.shutdown
  JoobQ.shutdown
end
```
{% endcode %}
{% endstep %}

{% step %}
## Run it against JoobQUI's Redis

```sh
REDIS_URL=redis://127.0.0.1:6421/0 LOG_LEVEL=fatal crystal run src/approval.cr
```

The run waits at `approval` until the program sends the signal, then completes. You should see:

```
Approved order 42
```
{% endstep %}

{% step %}
## Write a checkout saga

Create `src/checkout.cr`:

{% code title="src/checkout.cr" %}
```crystal
require "joobq_pro"
include JoobQPro::Workflows::DSL

# A visible test effect, not a durable inventory database.
module DemoInventory
  RELEASED = Atomic(Bool).new(false)
end

class ReserveInventory
  def perform(order_id : Int64, context : JoobQPro::Workflows::ActivityContext) : Int64
    order_id
  end
end

class ReleaseInventory
  def perform(reservation_id : Int64, context : JoobQPro::Workflows::ActivityContext) : Int64
    DemoInventory::RELEASED.set(true)
    reservation_id
  end
end

class DeclinePayment
  def perform(order_id : Int64, context : JoobQPro::Workflows::ActivityContext) : String
    raise JoobQPro::Workflows::NonRetryableError.new("Card declined")
  end
end

Checkout = workflow "compensated-checkout", timeout: 1.minute do
  step :reserve, ReserveInventory,
    compensate: compensation(ReleaseInventory, input: output(:reserve))
  step :charge, DeclinePayment
end

JoobQ.configure { |config| config.rest_api_enabled = false }
worker = JoobQPro::Workflows::Worker.new(activity_workers: 1, orchestrators: 1, scheduler: false)
begin
  worker.register(Checkout).start
  id = worker.client.start("compensated-checkout", 42_i64)
  begin
    worker.client.result(id, timeout: 10.seconds)
    raise "Expected payment failure"
  rescue error : JoobQPro::Workflows::WorkflowFailed
    raise "Unexpected failure" unless error.failure.try(&.["message"].as_s) == "Card declined"
    raise "Reservation was not released" unless DemoInventory::RELEASED.get
    puts "PASS failed payment released its reservation"
  end
ensure
  JoobQPro.shutdown
  JoobQ.shutdown
end
```
{% endcode %}

`reserve` declares a compensation, `ReleaseInventory`; `charge` always fails with a non-retryable error.
{% endstep %}

{% step %}
## Run the saga

```sh
REDIS_URL=redis://127.0.0.1:6421/0 LOG_LEVEL=fatal crystal run src/checkout.cr
```

You should see:

```
PASS failed payment released its reservation
```
{% endstep %}

{% step %}
## Look at both runs in JoobQUI

Open **Workflows**. You should see an `order-review` run with status **completed** and a `compensated-checkout` run with status **failed**. Open the failed run: its history shows `charge` failing and the compensation of `reserve` running after it.

[Screenshot: The Workflows page with order-review completed and compensated-checkout failed]
{% endstep %}
{% endstepper %}

You have run a workflow that waited for outside input and a saga that undid its completed step, and found both in the console.

## Next steps

- [Workflows and sagas](https://joobq-website.onrender.com/docs/explanation/durable-workflows): how the history and compensation work.
- [Operate workflows in production](../how-to/operate-workflows-in-production.md): signal, cancel and retry runs from the console.
- [Automate schedules and alerts](03-schedules-and-alerts.md): the next tutorial.
