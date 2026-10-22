require "joobq_pro"

# A showcase workflow for trying the console against a real engine: it retries a flaky payment,
# waits for a manager's approval signal, and undoes earlier steps (a saga) when packing fails.
module JoobQUI::Demo
  alias WF = JoobQPro::Workflows

  struct Order
    include JSON::Serializable

    getter order : String = "demo"
    getter amount : Int32 = 100
    # "charge" fails the first payment attempt (a retry fixes it); "pack" fails for good (compensation runs).
    getter fault : String? = nil
  end

  struct Ref
    include JSON::Serializable

    getter ref : String = ""
  end

  class ReserveInventory
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      sleep 300.milliseconds
      JSON.parse({reservation: "res-#{input.order}"}.to_json)
    end
  end

  class ReleaseInventory
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
      sleep 200.milliseconds
      "released"
    end
  end

  class ChargeCard
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : JSON::Any
      sleep 400.milliseconds
      raise "payment gateway timed out" if input.fault == "charge" && ctx.attempt == 1

      JSON.parse({charge: "ch-#{input.order}-#{ctx.attempt}", amount: input.amount}.to_json)
    end
  end

  class RefundCard
    def perform(input : JSON::Any, ctx : JoobQPro::Workflows::ActivityContext) : String
      sleep 200.milliseconds
      "refunded"
    end
  end

  class PackItems
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : String
      sleep 300.milliseconds
      raise JoobQPro::Workflows::NonRetryableError.new("warehouse reported the item is out of stock") if input.fault == "pack"

      "packed"
    end
  end

  class NotifyCustomer
    def perform(input : Order, ctx : JoobQPro::Workflows::ActivityContext) : String
      "notified #{input.order}"
    end
  end

  {% for activity in %w[ReserveInventory ReleaseInventory ChargeCard RefundCard PackItems NotifyCustomer] %}
    JoobQPro::Workflows.register_activity JoobQUI::Demo::{{ activity.id }}
  {% end %}

  def self.order_fulfilment : JoobQPro::Workflows::Definition
    order = JSON.parse(%({"order":"${input.order}","amount":"${input.amount}","fault":"${input.fault}"}))
    WF::Definition.new("order-fulfilment", [
      WF::Step.activity("reserve_inventory", "ReserveInventory", input: order,
        compensate: WF::Compensation.new("ReleaseInventory")),
      WF::Step.activity("charge_card", "ChargeCard", ["reserve_inventory"], input: order,
        retry: WF::RetryPolicy.new(max_attempts: 3, initial_ms: 1_500_i64),
        compensate: WF::Compensation.new("RefundCard")),
      WF::Step.signal("manager_approval", "approve", ["charge_card"], timeout_ms: 600_000_i64),
      WF::Step.activity("pack_items", "PackItems", ["manager_approval"], input: order),
      WF::Step.timer("cool_down", 2_000_i64, ["pack_items"]),
      WF::Step.activity("notify_customer", "NotifyCustomer", ["cool_down"], input: order),
    ], queries: {"progress" => "${steps}"}).validate!
  end
end
