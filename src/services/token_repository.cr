module JoobQUI
  # Admin-made API tokens in the `tokens` table. Only hashes are stored.
  class TokenRepository < Api::TokenStore
    TOUCH_EVERY = 1.minute

    def create(name : String, hash : String, role : Api::Role, created_by : String, created_by_id : Int64?, expires_at : Time?) : Api::ApiToken
      TokenRecord.create!(name: name, token_hash: hash, role: role.wire,
        created_by: Api.clean(created_by, 255), created_by_account_id: created_by_id,
        created_at: Time.utc, expires_at: expires_at.try(&.to_utc)).to_api
    rescue ex
      raise Api::TokenStore::NameTaken.new if AccountService.unique_violation?(ex) && ex.message.to_s.includes?("name")
      raise ex
    end

    def get(id : Int64) : Api::ApiToken?
      TokenRecord.find(id).try(&.to_api)
    end

    def list(offset : Int32, limit : Int32) : Array(Api::ApiToken)
      TokenRecord.order(id: :desc).limit(limit).offset(offset).all.map(&.to_api)
    end

    def revoke(id : Int64) : Api::ApiToken?
      TokenRecord.update_by(
        {:id => id, :revoked_at => nil} of Symbol => DB::Any,
        {:revoked_at => Time.utc} of Symbol => DB::Any)
      get(id)
    end

    def find_active(hash : String) : Api::ActiveToken?
      record = TokenRecord.find_by(token_hash: hash) || return
      token = record.to_api
      return unless token.status == "active"

      now = Time.utc
      stale = record.last_used_at.nil? || record.last_used_at.not_nil! <= now - TOUCH_EVERY
      if stale
        # Conditional, so two instances seeing the same token at once write once.
        TokenRecord.update_where(last_used_at: now) do |row|
          (row.id == token.id) & (row.last_used_at.null | (row.last_used_at <= now - TOUCH_EVERY))
        end
      end
      Api::ActiveToken.new(token, record.created_by_account_id)
    end
  end
end
