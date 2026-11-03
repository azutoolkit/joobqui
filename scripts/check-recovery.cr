require "../src/cli/control_plane_cli"
alias CP = JoobQUI::ControlPlane
begin
  config = CP::Configuration.new
  uri = URI.parse(config.database_url)
  if ENV["RECOVERY_MODE"] == "seed"
    DB.open(uri.to_s) do |db|
      org = CP::PostgresOrganizations.new(db).create("recovery-#{UUID.random}", "Recovery fixture")
      env = CP::PostgresEnvironments.new(db, config.box).create(org.id, "restore-check", "Restore fixture", "rediss://fixture:recovery-fixture-password@redis.example")
      puts({organization_id: org.id.to_s, environment_id: env.id.to_s}.to_json)
    end
  else
    uri.path = "/#{ENV["RESTORE_DATABASE"]}"
    scope = JoobQPro::Tenancy::Scope.new(UUID.new(ENV["RECOVERY_ORGANIZATION"]), UUID.new(ENV["RECOVERY_ENVIRONMENT"]))
    DB.open(uri.to_s) do |db|
      raise "Restored schema is not current" unless CP::Migrations.ready?(db)
      row = CP::PostgresEnvironments.new(db, config.box).find(scope).not_nil!
      plain = config.box.open(row.sealed_credentials, scope)
      raise "Restore decryption failed" unless plain == "rediss://fixture:recovery-fixture-password@redis.example"
      ring = "recovery-#{Random::Secure.hex(4)}:#{Base64.strict_encode(Random::Secure.random_bytes(32))},#{CP::Configuration.secret(ENV, "JOOBQUI_ENCRYPTION_KEYS")}"
      rotated = CP::SecretBox.new(ring)
      raise "Retained key recovery failed" unless rotated.open(row.sealed_credentials, scope) == plain
      sealed = rotated.seal(plain, scope)
      db.exec("UPDATE environments SET sealed_credentials=$1,credential_revision=credential_revision+1 WHERE organization_id=$2 AND id=$3", sealed, scope.organization_id, scope.environment_id)
      reread = CP::PostgresEnvironments.new(db, rotated).find(scope).not_nil!
      raise "Rotated key recovery failed" unless rotated.open(reread.sealed_credentials, scope) == plain
      refused = false
      begin
        config.box.open(reread.sealed_credentials, scope)
      rescue CP::SecretBox::Invalid
        refused = true
      end
      raise "Missing-key refusal failed" unless refused
      puts "Restored schema, sealed credentials, retained keys, rotated keys and missing-key refusal verified"
    end
  end
rescue ex
  STDERR.puts({event: "recovery_check_failed", error_type: ex.class.name}.to_json)
  exit 1
end
