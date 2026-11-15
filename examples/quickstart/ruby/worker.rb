require "joobq"

class WelcomeEmail
  include JoobQ::Job
  job_name "welcome.email"
  queue "default"

  def self.perform(payload, ctx)
    puts "Welcome email sent to #{payload["to"]}"
    { "sent_to" => payload["to"] }
  end
end

client = JoobQ::Client.new(gateway_url: ENV.fetch("JOOBQ_GATEWAY_URL"), token: ENV.fetch("JOOBQ_SDK_TOKEN"))
worker = JoobQ::Worker.new(client: client, worker_id: "welcome-worker-1", task_queues: ["default"])
worker.register_job(WelcomeEmail)
worker.start
