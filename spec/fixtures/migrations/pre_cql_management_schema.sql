ALTER TABLE organizations ADD COLUMN IF NOT EXISTS settings_revision BIGINT NOT NULL DEFAULT 1;
ALTER TABLE environments ADD COLUMN IF NOT EXISTS settings_revision BIGINT NOT NULL DEFAULT 1;
ALTER TABLE control_tokens ADD COLUMN IF NOT EXISTS id UUID NOT NULL DEFAULT gen_random_uuid();
CREATE UNIQUE INDEX IF NOT EXISTS control_tokens_identity ON control_tokens(id);
ALTER TABLE control_alert_rules ADD COLUMN IF NOT EXISTS revision BIGINT NOT NULL DEFAULT 1;
ALTER TABLE control_alert_rules ADD COLUMN IF NOT EXISTS observation JSONB NOT NULL DEFAULT '{}';
ALTER TABLE control_alert_rules ADD COLUMN IF NOT EXISTS observed_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS control_alert_rules_scope ON control_alert_rules(organization_id,environment_id,id);
CREATE INDEX IF NOT EXISTS control_audit_tenant_page ON control_audit(organization_id,id DESC);
