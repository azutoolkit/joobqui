# The start-up order of src/self_hosted.cr, reduced to the settings step: the bootstrap module and Settings::Boot run
# BEFORE the application is required (its top-level code has not run yet), with saved values that break the start-up
# rules. spec/settings/boot_smoke_spec.cr compiles and runs this program and reads what it prints.
require "json"
require "../../src/initializers/secret_files"
require "../../src/services/bootstrap"
require "../../src/services/settings/boot"

JoobQUI::Bootstrap.remember_environment(ENV)
saved = {
  "JOOBQUI_OIDC_ISSUER"                => "https://idp.example", # no client id: single sign-on would not start
  "JOOBQUI_OIDC_ONLY"                  => "true",
  "JOOBQUI_REQUIRE_EMAIL_VERIFICATION" => "true", # production without mail
  "JOOBQUI_SIGNUP"                     => "open",
  "JOOBQUI_SESSION_TTL_MINUTES"        => "120",
}.transform_values { |value| JoobQUI::Settings::Saved.new(value, Time.utc, "smoke") }
filled = JoobQUI::Settings::Boot.apply(saved, ENV, ->(text : String) { STDOUT.puts "ERROR-LINE #{text}"; nil })
STDOUT.puts({filled: filled.sort, signup: ENV["JOOBQUI_SIGNUP"]?, issuer: ENV["JOOBQUI_OIDC_ISSUER"]?,
             not_applied: JoobQUI::Settings::Boot.not_applied.map(&.name).sort}.to_json)
STDOUT.flush

require "../../src/joobqui"
STDOUT.puts "APP-LOADED #{JoobQUI::Api::SignUp.from_env.to_s.downcase}"
