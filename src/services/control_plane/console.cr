module JoobQUI::ControlPlane
  record OrganizationAccess, id : UUID, slug : String, name : String, role : String do
    include JSON::Serializable
  end

  abstract class OrganizationsReader
    abstract def list(account_id : Int64) : Array(OrganizationAccess)
  end

  class PostgresOrganizationsReader < OrganizationsReader
    def initialize(@db : DB::Database); end

    def list(account_id : Int64) : Array(OrganizationAccess)
      @db.query_all("SELECT o.id,o.slug,o.name,m.role FROM organizations o JOIN organization_memberships m ON m.organization_id=o.id WHERE m.account_id=$1 ORDER BY o.slug LIMIT 100", account_id) do |r|
        OrganizationAccess.new(r.read(UUID), r.read(String), r.read(String), r.read(String))
      end
    end
  end

  class ConsoleDirectory
    def initialize(@organizations : OrganizationsReader, _directory = nil); end

    def organizations(principal : Principal) : String
      rows = @organizations.list(principal.account_id)
      rows = rows.select { |row| row.id == principal.organization_id } if principal.organization_locked
      platform_admin = principal.responds_to?(:platform_admin?) && principal.platform_admin?
      {
        organizations:       rows,
        organization_id:     principal.organization_id.to_s,
        account_id:          principal.account_id,
        role:                principal.role.to_s.downcase,
        environment_id:      principal.environment_id.try(&.to_s),
        organization_locked: principal.organization_locked,
        mfa_enrolling:       principal.mfa_enrolling,
        platform_admin:      platform_admin,
      }.to_json
    end
  end
end
