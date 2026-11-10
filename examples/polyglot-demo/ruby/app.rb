#!/usr/bin/env ruby
# frozen_string_literal: true

# Acme Commerce — Customer Lifecycle & CRM Microservice (Ruby SDK)
# Demonstrates the unified JoobQ Job & Workflow DSL (`include JoobQ::Job`, `JoobQ.workflow`,
# `step`, `input`, `output`, `retry_policy`, `compensation`, `JoobQ::NonRetryableError`,
# `worker.register_job`, `worker.register_workflow`) mirroring `JoobQ::Job` & `JoobQPro::Workflows::DSL`.

require "time"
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

  def deprovision_crm_account(crm_account_id:)
    { "deprovisioned" => true, "crm_account_id" => crm_account_id }
  end
end

# The application, booted once when the process starts. The worker runs inside it, so handlers call it directly; the
# tenant a job is for comes from its request context (`ctx.context["tenant_id"]`).
CRM = CrmApplication.new

# 1. Declarative Job Definition (mirrors `JoobQ::Job`)
class TransactionalEmailJob
  include JoobQ::Job

  queue "crm-ruby"
  retries 3
  encrypted_fields "recipient"

  def self.perform(payload, ctx)
    data = payload.is_a?(Hash) ? payload : {}
    tenant_id = (ctx.context["tenant_id"] || "acme-global").to_s
    template  = (data["template"] || "order_confirmed").to_s
    recipient = (data["recipient"] || "ops@#{tenant_id}.example.com").to_s

    CRM.deliver_email(
      tenant_id: tenant_id,
      template: template,
      recipient: recipient,
      metadata: data
    )
  end
end

# 2. Declarative Workflow Definition (mirrors `JoobQPro::Workflows::DSL`)
CustomerOnboardingWorkflow = JoobQ.workflow("CustomerOnboardingWorkflow", version: 1, timeout_ms: 900_000, task_queue: "crm-ruby") do
  step :provision_crm_workspace,
       ->(inp, ctx) {
         tenant_id = (ctx.context["tenant_id"] || inp["tenant_id"] || "acme-new").to_s
         plan = (inp["plan"] || "enterprise").to_s
         CRM.provision_crm_account(tenant_id: tenant_id, plan: plan)
       },
       input: { tenant_id: input(:tenant_id), plan: input(:plan) },
       retry: retry_policy(attempts: 3, initial_ms: 500),
       compensate: compensation(
         ->(inp, ctx) { CRM.deprovision_crm_account(crm_account_id: inp["crm_account_id"]) },
         input: output(:provision_crm_workspace)
       )

  step :send_welcome_email,
       ->(inp, ctx) {
         tenant_id = (ctx.context["tenant_id"] || inp["tenant_id"] || "acme-new").to_s
         CRM.deliver_email(
           tenant_id: tenant_id,
           template: "welcome_onboarding",
           recipient: "founder@#{tenant_id}.io",
           metadata: inp
         )
       },
       input: {
         tenant_id: input(:tenant_id),
         crm_account_id: output(:provision_crm_workspace, :crm_account_id)
       }
end

gateway_url = ENV.fetch("JOOBQ_GATEWAY_URL", "http://127.0.0.1:8080")
sdk_token   = ENV.fetch("JOOBQUI_SDK_TOKEN", "demo-polyglot-sdk-token")
worker_id   = ENV.fetch("JOOBQ_WORKER_ID", "rb-crm-mailer-#{Process.pid}")

client = JoobQ::Client.new(
  gateway_url: gateway_url,
  token: sdk_token,
  context_provider: -> { { "origin_service" => CRM.service_name, "region" => CRM.region } }
)

worker = JoobQ::Worker.new(
  client: client,
  worker_id: worker_id,
  concurrency: 4,
  service_name: CRM.service_name,
  team: ENV.fetch("JOOBQ_TEAM", "commerce-checkout")
)

worker.use do |ctx, next_fn|
  ctx.heartbeat(lease_ttl_ms: 30_000)
  next_fn.call
end

worker.register_job(TransactionalEmailJob)
worker.register_workflow(CustomerOnboardingWorkflow)

running = true
Signal.trap("INT") { running = false }
Signal.trap("TERM") { running = false }

puts "[ruby] Starting #{CRM.service_name} worker=#{worker_id} queues=#{worker.task_queues.join(',')}"
$stdout.flush

# This app drives the poll loop itself, so it sends the workflow's blueprint itself too (`worker.start` would): a
# workflow nobody registered cannot be started.
begin
  client.register_blueprint(CustomerOnboardingWorkflow, worker_id: worker_id)
rescue StandardError => e
  warn "joobq: blueprint of CustomerOnboardingWorkflow refused: #{e.message}"
end

begin
  client.register_worker(
    worker_id: worker_id,
    task_queues: worker.task_queues,
    concurrency: 4,
    service_name: CRM.service_name,
    team: ENV["JOOBQ_TEAM"]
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
        task_queues: worker.task_queues,
        concurrency: 4,
        service_name: CRM.service_name,
        team: ENV["JOOBQ_TEAM"]
      )
      last_reg = Time.now.to_f
    end
    tasks = client.poll_tasks(worker_id: worker_id, task_queues: worker.task_queues, max_tasks: 4)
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
