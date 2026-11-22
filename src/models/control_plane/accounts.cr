module JoobQUI::ControlPlane::Records
  # Control-plane identity uses the caller's pool/transaction, independently of
  # the self-hosted AccountRecord and its additional MFA/SSO columns.
  struct Account
    include CQL::Model(Int64)
    db_context schema: SCHEMA, table: :accounts

    getter email : String
    getter username : String
    getter password_hash : String
    getter active : Bool
    getter role : String
    getter mfa_enabled : Bool
    getter email_verified : Bool
    getter created_at : Time
    getter updated_at : Time
    getter platform_admin : Bool
    getter terms_accepted_at : Time?
    getter terms_version : String?

    def platform_admin? : Bool
      @platform_admin
    end
  end
end
