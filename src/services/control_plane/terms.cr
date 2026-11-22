module JoobQUI::ControlPlane
  # The version of the Terms of Service and Privacy Policy a customer accepts: the effective date the website prints on
  # them (`legalConfig.effectiveDate`, website/src/legal/legal-config.mjs). `website/tests/terms-version.test.mjs` fails
  # when the two differ: change both together, and only for a material change that needs a new acceptance.
  TERMS_VERSION = "2026-11-19"
end
