require "authly"
require "db"
require "digest/sha256"

module JoobQUI::Identity
  class TokenStore
    include Authly::TokenStore

    def initialize(@db : DB::Database); end

    def store(token_id : String, payload)
      json = JSON.parse(payload.to_json)
      expires = Time.unix(json["exp"].as_i64)
      # Scale expiry cleanup with issuance (especially 30-second delegated
      # grants), in addition to the idle maintenance sweep. Never remove live
      # replay/revocation records, and avoid waiting on other cleanup workers.
      @db.exec("DELETE FROM authly_tokens WHERE key_hash IN (SELECT key_hash FROM authly_tokens WHERE expires_at<now() ORDER BY expires_at LIMIT 2 FOR UPDATE SKIP LOCKED)")
      @db.exec("INSERT INTO authly_tokens(key_hash,payload,expires_at) VALUES($1,$2::jsonb,$3) ON CONFLICT(key_hash) DO UPDATE SET payload=EXCLUDED.payload,expires_at=EXCLUDED.expires_at", key(token_id), json.to_json, expires)
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    def fetch(token_id : String) : Hash(String, JSON::Any)
      text = @db.query_one?("SELECT payload::text FROM authly_tokens WHERE key_hash=$1 AND expires_at>now() AND revoked=false", key(token_id), as: String) || raise Authly::Error.invalid_token
      JSON.parse(text).as_h
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    def revoked?(token_id : String) : Bool
      @db.query_one?("SELECT revoked OR expires_at<=now() FROM authly_tokens WHERE key_hash=$1", key(token_id), as: Bool) != false
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    def valid?(token_id : String) : Bool
      !revoked?(token_id)
    end

    def revoke(token_id : String)
      revoke(token_id, 1.hour)
    end

    def revoke(token_id : String, ttl : Time::Span)
      @db.exec("INSERT INTO authly_tokens(key_hash,expires_at,revoked) VALUES($1,$2,true) ON CONFLICT(key_hash) DO UPDATE SET revoked=true,expires_at=GREATEST(authly_tokens.expires_at,EXCLUDED.expires_at)", key(token_id), Time.utc + ttl)
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    def consume(token_id : String) : Bool
      consume(token_id, 1.hour)
    end

    # Issued authorization codes need no stored payload. Unique insertion is
    # the atomic redemption gate; consumed identifiers outlive their codes.
    def consume(token_id : String, ttl : Time::Span) : Bool
      @db.exec("INSERT INTO authly_tokens(key_hash,expires_at,revoked) VALUES($1,$2,true) ON CONFLICT(key_hash) DO NOTHING", key(token_id), Time.utc + ttl).rows_affected == 1
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    private def key(token_id : String) : String
      Digest::SHA256.hexdigest(token_id)
    end
  end

  class StateStore
    include Authly::StateStore

    def initialize(@db : DB::Database); end

    def store(state : String, ttl : Time::Span = 5.minutes)
      @db.exec("INSERT INTO authly_states(key_hash,expires_at) VALUES($1,$2)", Digest::SHA256.hexdigest(state), Time.utc + ttl)
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    def valid?(state : String) : Bool
      @db.query_one?("SELECT true FROM authly_states WHERE key_hash=$1 AND expires_at>now()", Digest::SHA256.hexdigest(state), as: Bool) == true
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end

    def consume(state : String) : Bool
      @db.exec("DELETE FROM authly_states WHERE key_hash=$1 AND expires_at>now()", Digest::SHA256.hexdigest(state)).rows_affected == 1
    rescue DB::Error
      raise Authly::StoreUnavailable.new("Identity store unavailable")
    end
  end
end
