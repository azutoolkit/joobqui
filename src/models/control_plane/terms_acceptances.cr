module JoobQUI::ControlPlane::Records
  struct TermsAcceptance
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :terms_acceptances
    getter organization_id : UUID
    getter account_id : Int64?
    getter email : String?
    getter terms_version : String
    getter context : String
    getter accepted_at : Time
  end
end
