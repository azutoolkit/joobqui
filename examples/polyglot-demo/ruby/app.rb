#!/usr/bin/env ruby
# frozen_string_literal: true

# Acme Commerce — Customer Lifecycle & CRM Microservice (Ruby SDK)
# Runs an embedded JoobQ::Worker inside a simulated Ruby service with `ctx.app`,
# `ctx.context` propagation, and `ctx.step` workflow checkpoints.

require_relative "../../../sdks/ruby/lib/joobq"

class SmtpRelayTimeoutError < StandardError; end

class CrmApplication
  attr_reader :service_name, :region, :smtp_pool_size

  def initialize(service_name: "customer-lifecycle-crm", region: ENV.fetch("APP_REGION", "us-east-1"))
    @service_name = service_name
    @region = region
    @smtp_pool_size = 12
  end

  def deliver_email(tenant_id:, template:, recipient:, metadata:)
    sleep(rand(0.015..0.045))
    if metadata["simulate_bounce"]
      raise SmtpRelayTimeoutError, "SMTP 451 4.4.2 Relay timeout delivering template=#{template} for tenant=#{tenant_id}"
    end

    {
      "message_id" => "msg_#{tenant_id}_#{rand(10_000..99_999)}",
      "template" => template,
      "recipient" => recipient,
      "delivered_at" => Time.now.utc.iso8601
    }
  end

  def provision_crm_account(tenant_id:, plan:)
    sleep(0.02)
    {
      "crm_account_id" => "crm_#{tenant_id}_#{rand(1000..9999)}",
      "plan" => plan,
      "segment" => plan == "enterprise" ? "high-touch" : "self-serve"
    }
  end
end

gateway_url = ENV.fetch("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080")
sdk_token   = ENV.fetch("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token")
worker_id   = ENV.fetch("JOOBQ_WORKER_ID", "rb-crm-mailer-#{Process.pid}")
queues      = ["crm-ruby"]

app = CrmApplication.new

client = JoobQ::Client.new(
  gateway_url: gateway_url,
  token: sdk_token,
  context_provider: -> { { "origin_service" => app.service_name, "region" => app.region } }
)

worker = JoobQ::Worker.new(
  client: client,
  worker_id: worker_id,
  task_queues: queues,
  app_context: app,
  concurrency: 4,
  service_name: app.service_name
)

worker.use do |ctx, next_fn|
  ctx.heartbeat(lease_ttl_ms: 30_000)
  next_fn.call
end

# 1. Job Handler: TransactionalEmailJob
worker.handle_job("TransactionalEmailJob") do |payload, ctx|
  data = payload.is_a?(Hash) ? payload : {}
  tenant_id = (ctx.context["tenant_id"] || "acme-global").to_s
  template  = (data["template"] || "order_confirmed").to_s
  recipient = (data["recipient"] || "ops@#{tenant_id}.example.com").to_s

  ctx.app.deliver_email(
    tenant_id: tenant_id,
    template: template,
    recipient: recipient,
    metadata: data
  )
end

# 2. Workflow Handler: CustomerOnboardingWorkflow
worker.handle_workflow("CustomerOnboardingWorkflow") do |input, ctx|
  data = input.is_a?(Hash) ? input : {}
  tenant_id = (ctx.context["tenant_id"] || data["tenant_id"] || "acme-new").to_s
  plan      = (data["plan"] || "enterprise").to_s

  crm_profile = ctx.step("provision-crm-workspace") do
    ctx.app.provision_crm_account(tenant_id: tenant_id, plan: plan)
  end

  welcome_mail = ctx.step("send-welcome-email") do
    ctx.app.deliver_email(
      tenant_id: tenant_id,
      template: "welcome_onboarding",
      recipient: "founder@#{tenant_id}.io",
      metadata: data
    )
  end

  {
    "tenant_id" => tenant_id,
    "crm_account_id" => crm_profile["crm_account_id"],
    "welcome_message_id" => welcome_mail["message_id"]
  }
end

running = true
Signal.trap("INT") { running = false }
Signal.trap("TERM") { running = false }

puts "[ruby] Starting #{app.service_name} worker=#{worker_id} queues=#{queues.join(',')}"
$stdout.flush

begin
  client.register_worker(
    worker_id: worker_id,
    task_queues: queues,
    concurrency: 4,
    service_name: app.service_name
  )
rescue StandardError
  nil
end

last_reg = Time.now.to_f
while running
  begin
    if Time.now.to_f - last_reg > 10.0
      client.register_worker(
        worker_id: worker_id,
        task_queues: queues,
        concurrency: 4,
        service_name: app.service_name
      )
      last_reg = Time.now.to_f
    end
    tasks = client.poll_tasks(worker_id: worker_id, task_queues: queues, max_tasks: 4)
    if tasks.empty?
      sleep(0.35)
      next
    end
    tasks.each { |task| worker.process_task(task) }
  rescue StandardError
    sleep(0.35)
  end
end

begin
  client.deregister_worker(worker_id: worker_id)
rescue StandardError
  nil
end
