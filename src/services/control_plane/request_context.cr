require "http"
require "azu"
require "authly"
require "./job_ports"

class HTTP::Server::Context
  @joobqui_principal : JoobQUI::ControlPlane::Principal?
  property joobqui_tenant : JoobQUI::ControlPlane::TenantContext?

  def joobqui_principal : JoobQUI::ControlPlane::Principal?
    @joobqui_principal || @principal.as?(JoobQUI::ControlPlane::Principal)
  end

  def joobqui_principal=(principal : JoobQUI::ControlPlane::Principal?) : JoobQUI::ControlPlane::Principal?
    @joobqui_principal = principal
    if principal
      self.principal = principal
      self.authly_claims = principal.authly_claims
    elsif @principal.is_a?(JoobQUI::ControlPlane::Principal)
      self.principal = nil
      self.authly_claims = nil
    end
    principal
  end
end
