require "http"
require "azu"
require "authly"
require "./job_ports"

class HTTP::Server::Context
  property joobqui_tenant : JoobQUI::ControlPlane::TenantContext?
end
