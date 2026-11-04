require "spec"
require "../../src/cli/control_plane_cli"
require "azu/testing"

# Shared fixtures of the control-plane specs that need PostgreSQL (`CONTROL_TEST_DATABASE_URL`).
module ControlPlaneSpec
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  # A rate limiter that allows everything, or nothing when `enabled` is false.
  class Limit < CP::RateLimiter
    property enabled = true

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      enabled
    end
  end

  def self.box : CP::SecretBox
    CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
  end

  def self.account(db : DB::Database, name : String, email = "#{UUID.random}@example.test") : Int64
    db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES($1,$2,'unused') RETURNING id", email, name, as: Int64)
  end

  def self.headers(token : String) : HTTP::Headers
    HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/json", "X-Requested-With" => "joobqui"}
  end
end
