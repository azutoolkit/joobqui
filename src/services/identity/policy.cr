require "db"

module JoobQUI::Identity
  class Policy
    def self.mfa_required?(db : DB::Database, account : Int64) : Bool
      roles = (ENV["JOOBQUI_MFA_REQUIRED_ROLES"]? || "").split(',').map(&.strip).reject(&.empty?)
      raise ArgumentError.new("Invalid JOOBQUI_MFA_REQUIRED_ROLES") unless roles.all? { |role| %w[admin operator viewer].includes?(role) }
      db.query_all("SELECT role FROM organization_memberships WHERE account_id=$1", account, as: String).any? { |role| roles.includes?(role) }
    end
  end
end
