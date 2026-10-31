require "json"

module JoobQUI
  # Customer-side projection only. Invoke with the authoritative engine Definition
  # and State after processing a run, and periodically for active/waiting runs.
  # No worker code, inputs, outputs, signals or errors cross this boundary.
  module WorkflowPublisher
    SCRIPT = <<-LUA
      local key='joobqui:workflow:run:v1:'..ARGV[1]
      local meta='joobq_pro:wf:meta:'..ARGV[1]
      if redis.call('HGET',meta,'def_hash')~=ARGV[2] then return 0 end
      local seq=redis.call('HGET',meta,'seq')
      if seq~=ARGV[3] then return 0 end
      if redis.call('STRLEN',key)>131072 then return redis.error_reply('observation too large') end
      local old=redis.call('GET',key)
      if old then
        local ok,v=pcall(cjson.decode,old)
        if not ok then return redis.error_reply('invalid observation') end
        if tonumber(v.seq)>tonumber(ARGV[3]) then return 0 end
      end
      redis.call('SET',key,ARGV[4],'EX',604800)
      return 1
      LUA

    def self.publish(connection, definition, state) : Bool
      definition.validate!
      valid = /\A[A-Za-z0-9_.:-]{1,100}\z/
      raise ArgumentError.new("Invalid workflow projection") unless valid.matches?(state.workflow_id) && state.name == definition.name && state.def_hash == definition.hash_id && state.seq >= 0 && (1..200).includes?(definition.steps.size) && definition.name.bytesize <= 200
      edges = 0
      levels = {} of String => Int32
      remaining = definition.steps.dup
      until remaining.empty?
        ready = remaining.select { |step| step.depends_on.all? { |id| levels.has_key?(id) } }
        raise ArgumentError.new("Invalid dependencies") if ready.empty?
        ready.each do |step|
          raise ArgumentError.new("Invalid workflow step") unless valid.matches?(step.id) && step.depends_on.size <= 20
          edges += step.depends_on.size
          levels[step.id] = step.depends_on.empty? ? 0 : step.depends_on.max_of { |id| levels[id] } + 1
          remaining.delete(step)
        end
      end
      raise ArgumentError.new("Too many dependencies") if edges > 1000
      slots = Hash(Int32, Int32).new(0)
      nodes = definition.steps.map do |step|
        current = state.step(step.id)
        level = levels[step.id]
        slot = slots[level]; slots[level] += 1
        duration = if started = current.started_at
                     current.closed_at.try { |closed| "#{Math.max(0_i64, closed - started)} ms" } || "In progress"
                   else
                     "Not started"
                   end
        {id: step.id, label: step.id, kind: step.kind.to_s, status: current.status.to_s.downcase, duration: duration, x: level * 280, y: slot * 200, dependsOn: step.depends_on}
      end
      body = {version: 1, id: state.workflow_id, name: state.name, definition_hash: state.def_hash, seq: state.seq.to_s, status: state.status.to_s.downcase, description: "Worker-published dependency observation", observed_at: Time.utc.to_rfc3339, nodes: nodes}.to_json
      raise ArgumentError.new("Workflow projection too large") if body.bytesize > 131072
      connection.command(["EVAL", SCRIPT, "0", state.workflow_id, state.def_hash, state.seq.to_s, body]).to_s == "1"
    end
  end
end
