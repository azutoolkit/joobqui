-- The marketing funnel's stages 3 to 8, as counts of customer organizations (docs/strategy/marketing-factory-plan.md,
-- section 2). The one definition of each stage: every report reads this file and none recomputes a stage its own way.
--
-- It returns one row with one JSON document. It selects counts only: no name, address or email leaves the database,
-- and it writes nothing (the weekly workflow also opens its session read-only).
--
-- psql variables:
--   week_start     the Monday (UTC) the reported week starts on, as YYYY-MM-DD
--   exclude_slugs  comma-separated organization slugs to leave out (test organizations), or empty
--   psql -v week_start=2026-11-23 -v exclude_slugs= -At -f script/funnel.sql
-- spec/control_plane/funnel_sql_spec.cr runs this file against the migrated schema, so a renamed column fails a spec
-- before it fails a Monday report.
WITH span AS (
  SELECT (:'week_start'::date)::timestamp AT TIME ZONE 'UTC'     AS from_ts,
         (:'week_start'::date + 7)::timestamp AT TIME ZONE 'UTC' AS to_ts
),
-- Customer organizations: not the listed test ones, and none that a platform admin belongs to (our own).
orgs AS (
  SELECT o.id, o.created_at
  FROM organizations o
  WHERE o.slug <> ALL (string_to_array(:'exclude_slugs', ','))
    AND NOT EXISTS (
      SELECT 1
      FROM organization_memberships m
      JOIN accounts a ON a.id = m.account_id
      WHERE m.organization_id = o.id AND a.platform_admin
    )
),
-- Stage 4: the 14-day trial was started (Ledger#mint_trial sets it once per organization).
trial AS (
  SELECT b.organization_id AS id, b.pro_trial_issued_at AS at
  FROM billing_accounts b
  JOIN orgs o ON o.id = b.organization_id
  WHERE b.pro_trial_issued_at IS NOT NULL
),
-- Stage 5: the organization's first server connected.
connected AS (
  SELECT d.organization_id AS id, min(d.created_at) AS at
  FROM licensed_deployments d
  JOIN orgs o ON o.id = d.organization_id
  GROUP BY d.organization_id
),
-- Stage 6: the first check-in that reported workers. Usage reports are kept 90 days (ControlPlane::Maintenance), so
-- this is exact for a week that just ended and not for history: the ledger keeps the history.
active AS (
  SELECT r.organization_id AS id, min(r.reported_at) AS at
  FROM pro_usage_reports r
  JOIN orgs o ON o.id = r.organization_id
  WHERE r.worker_count > 0
  GROUP BY r.organization_id
),
-- Stage 7: the first time Stripe's evidence made the subscription active (Ledger#update writes the audit row).
-- A licence granted by hand (manual_override) is not a payment and is not counted here.
paid AS (
  SELECT a.organization_id AS id, min(a.created_at) AS at
  FROM control_audit a
  JOIN orgs o ON o.id = a.organization_id
  WHERE a.actor = 'stripe' AND a.action LIKE 'billing.subscription:%' AND a.outcome = 'active'
  GROUP BY a.organization_id
),
-- Paying today: a verified subscription in a paid period, as Ledger#eligible? reads it, without trials and grants.
paying AS (
  SELECT b.organization_id AS id, b.extra_deployments
  FROM billing_accounts b
  JOIN orgs o ON o.id = b.organization_id
  WHERE b.subscription_id IS NOT NULL
    AND b.state = 'active'
    AND b.paid_until > now()
    AND b.manual_override = false
    AND b.financial_hold = false
),
-- A trial that is running now (Ledger::RUNNING_TRIAL).
running_trial AS (
  SELECT b.organization_id AS id, b.pro_trial_issued_at AS at
  FROM billing_accounts b
  JOIN orgs o ON o.id = b.organization_id
  WHERE b.trial_until IS NOT NULL
    AND b.trial_until > now()
    AND b.subscription_id IS NULL
    AND b.manual_override = false
)
SELECT json_build_object(
  'week_start', to_char(span.from_ts AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
  'week_end',   to_char(span.to_ts AT TIME ZONE 'UTC', 'YYYY-MM-DD'),
  -- Organizations that reached each stage for the first time during the week.
  'reached', json_build_object(
    'signup',    (SELECT count(*) FROM orgs      WHERE created_at >= span.from_ts AND created_at < span.to_ts),
    'trial',     (SELECT count(*) FROM trial     WHERE at >= span.from_ts AND at < span.to_ts),
    'connected', (SELECT count(*) FROM connected WHERE at >= span.from_ts AND at < span.to_ts),
    'active',    (SELECT count(*) FROM active    WHERE at >= span.from_ts AND at < span.to_ts),
    'paid',      (SELECT count(*) FROM paid      WHERE at >= span.from_ts AND at < span.to_ts)
  ),
  -- The state of things when the query ran.
  'now', json_build_object(
    'organizations',      (SELECT count(*) FROM orgs),
    'trials_running',     (SELECT count(*) FROM running_trial),
    -- A running trial older than two days whose organization never connected a server.
    'trials_stalled',     (SELECT count(*) FROM running_trial t
                           WHERE t.at < now() - interval '2 days'
                             AND NOT EXISTS (SELECT 1 FROM connected c WHERE c.id = t.id)),
    'paying',             (SELECT count(*) FROM paying),
    -- Stage 8: still paying 30 and 90 days after the first payment.
    'paying_30_days',     (SELECT count(*) FROM paying p JOIN paid f ON f.id = p.id WHERE f.at <= now() - interval '30 days'),
    'paying_90_days',     (SELECT count(*) FROM paying p JOIN paid f ON f.id = p.id WHERE f.at <= now() - interval '90 days'),
    -- Paid once, and neither paying nor licensed by hand today.
    'lapsed',             (SELECT count(*) FROM paid f
                           WHERE NOT EXISTS (SELECT 1 FROM paying p WHERE p.id = f.id)
                             AND NOT EXISTS (SELECT 1 FROM billing_accounts b
                                             WHERE b.organization_id = f.id AND b.manual_override
                                               AND b.state = 'active' AND b.paid_until > now())),
    'granted_by_hand',    (SELECT count(*) FROM billing_accounts b JOIN orgs o ON o.id = b.organization_id
                           WHERE b.manual_override AND b.state = 'active' AND b.paid_until > now()),
    'extra_deployments',  (SELECT coalesce(sum(extra_deployments), 0) FROM paying),
    'servers_checked_in_7_days', (SELECT count(*) FROM licensed_deployments d JOIN orgs o ON o.id = d.organization_id
                                  WHERE d.last_heartbeat_at > now() - interval '7 days')
  )
)
FROM span;
