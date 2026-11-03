module JoobQUI
  module OperationsPublisher
    LUA_PUBLISH_ARCHIVED = <<-LUA
      if redis.call('ZCARD','joobqui:archive:v1')>10000 then return redis.error_reply('archive directory over capacity') end
      redis.call('SET','joobqui:archive:v1:'..ARGV[1],ARGV[3])
      redis.call('ZADD','joobqui:archive:v1',ARGV[2],ARGV[1])
      redis.call('SET','joobqui:archive:published:v1','1')
      local old=redis.call('ZRANGE','joobqui:archive:v1',0,-10001)
      for _,id in ipairs(old) do redis.call('DEL','joobqui:archive:v1:'..id) end
      redis.call('ZREMRANGEBYRANK','joobqui:archive:v1',0,-10001)
      return 1
      LUA

    LUA_REMOVE_ARCHIVED = "redis.call('DEL','joobqui:archive:v1:'..ARGV[1]); redis.call('ZREM','joobqui:archive:v1',ARGV[1]); return 1"

    # Call only AFTER successful durable archive.write. Publishes no histories,
    # payloads, paths or remote URLs. Customer storage remains authoritative.
    def self.publish_archived(connection, run) : Nil
      id = run.run_id
      raise ArgumentError.new("Invalid archived run identifier") unless /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(id)
      body = {id: id, name: run.summary.name, status: run.summary.status.to_s.downcase, archived_at: run.archived_at, events: run.events.size, redacted: run.redacted}.to_json
      raise ArgumentError.new("Archive metadata too large") if body.bytesize > 16384
      if connection.is_a?(::Redis::PooledClient) || connection.is_a?(::Redis)
        connection.eval(LUA_PUBLISH_ARCHIVED, [] of String, [id, run.archived_at.to_s, body])
      else
        connection.command(["EVAL", LUA_PUBLISH_ARCHIVED, "0", id, run.archived_at.to_s, body])
      end
    end

    # Mirror a successful archive deletion so the directory stays accurate.
    def self.remove_archived(connection, id : String) : Nil
      raise ArgumentError.new("Invalid archived run identifier") unless /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(id)
      if connection.is_a?(::Redis::PooledClient) || connection.is_a?(::Redis)
        connection.eval(LUA_REMOVE_ARCHIVED, [] of String, [id])
      else
        connection.command(["EVAL", LUA_REMOVE_ARCHIVED, "0", id])
      end
    end

    # Call after registering worker queues and schedules, and on configuration changes.
    # schedule_controls=true asserts that the worker uses JoobQUI::Schedules::State.
    def self.publish(connection, queues : Array(String), schedules : JSON::Any = JSON.parse("[]"), schedule_controls : Bool = false) : Nil
      valid = /\A[A-Za-z0-9_.:-]{1,100}\z/
      raise ArgumentError.new("Invalid queue catalog") unless queues.size <= 100 && queues.all? { |q| valid.matches?(q) }
      entries = schedules.as_a
      raise ArgumentError.new("Too many schedules") if entries.size > 100
      ids = [] of String
      entries.each do |entry|
        id = entry["id"].as_s
        raise ArgumentError.new("Invalid schedule catalog") unless valid.matches?(id) && !ids.includes?(id) && queues.includes?(entry["queue"].as_s)
        %w[name expression timezone job_type].each { |field| raise ArgumentError.new("Invalid schedule field") unless (1..200).includes?(entry[field].as_s.bytesize) }
        ids << id
      end
      body = {version: 1, published_at: Time.utc.to_rfc3339, queues: queues.uniq, schedules: schedules, schedule_controls: schedule_controls}.to_json
      raise ArgumentError.new("Catalog too large") if body.bytesize > 65536
      connection.command(["SET", "joobqui:catalog:v1", body])
    end
  end
end
