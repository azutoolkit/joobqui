module JoobQUI::ControlPlane
  # Writes the proof that a customer accepted the Terms (`terms_acceptances`) and audits it (`terms.accept`). It takes the
  # caller's connection, so a sign-up records its acceptance in the transaction that creates the account. The audit row
  # names the actor only (`account:<id>`, or `stripe` for the consent Stripe reports), never an address.
  module TermsAcceptances
    CONTEXTS = %w[signup checkout]

    # Returns false when this organization already accepted this version in this context: nothing is written twice.
    def self.record(connection : DB::Connection, organization_id : UUID, context : String, *, account_id : Int64? = nil, email : String? = nil, version : String = TERMS_VERSION) : Bool
      raise ArgumentError.new("unknown terms context #{context}") unless CONTEXTS.includes?(context)
      inserted = connection.query_one?(
        "INSERT INTO terms_acceptances(id, organization_id, account_id, email, terms_version, context) VALUES ($1, $2, $3, $4, $5, $6) ON CONFLICT (organization_id, terms_version, context) DO NOTHING RETURNING true",
        UUID.random, organization_id, account_id, email, version, context, as: Bool) || false
      return false unless inserted
      connection.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'terms.accept', 'success')", organization_id, account_id ? "account:#{account_id}" : "stripe")
      true
    end
  end
end
