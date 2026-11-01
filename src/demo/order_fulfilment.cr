require "joobq_pro"

# A showcase workflow for trying the console against a real engine: it retries a flaky payment,
# waits for a manager's approval signal, and undoes earlier steps (a saga) when packing fails.
module JoobQUI::Demo
  extend JoobQPro::Workflows::DSL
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

  def self.order_fulfilment : JoobQPro::Workflows::Blueprint
    workflow "order-fulfilment" do
      order = {order: input(:order), amount: input(:amount), fault: input(:fault)}
      query "progress", ref("steps")
      step "reserve_inventory", ReserveInventory, input: order, compensate: compensation(ReleaseInventory)
      step "charge_card", ChargeCard, input: order, retry: retry_policy(attempts: 3, initial: 1500.milliseconds), compensate: compensation(RefundCard)
      wait_for "manager_approval", signal: "approve", timeout: 10.minutes
      step "pack_items", PackItems, input: order
      timer "cool_down", for: 2.seconds
      step "notify_customer", NotifyCustomer, input: order
    end
  end
end
