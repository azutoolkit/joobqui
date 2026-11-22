module JoobQUI::ControlPlane
  # The Terms of Service a new account accepts at sign-up, named by their effective date. It is stored on the account
  # (`accounts.terms_version`, `terms_accepted_at`). Change it together with `effectiveDate` in
  # website/src/legal/legal-config.mjs: a spec keeps the two equal.
  module Terms
    VERSION = "2026-11-19"
  end
end
