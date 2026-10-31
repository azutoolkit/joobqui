require "http"
require "./job_ports"

class HTTP::Server::Context
  property joobqui_principal : JoobQUI::ControlPlane::Principal?
  property joobqui_tenant : JoobQUI::ControlPlane::TenantContext?
end
