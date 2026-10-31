require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  # Control-plane identity uses the caller's pool/transaction, independently of
  # the self-hosted AccountRecord and its additional MFA/SSO columns.
  struct Account
    include CQL::Model(Int64)
    db_context schema: SCHEMA, table: :accounts
    include Persistence

    getter email : String
    getter username : String
    getter password_hash : String
    getter active : Bool
    getter role : String
    getter mfa_enabled : Bool
    getter email_verified : Bool
    getter created_at : Time
    getter updated_at : Time
  end
end
