#!/usr/bin/env python3
"""Validate the checked-in OpenAPI 3.1 contract, including every public operation."""
import json
from pathlib import Path
from openapi_spec_validator import validate
path = Path(__file__).resolve().parents[1]/'src/services/control_plane/openapi.json'
document = json.loads(path.read_text())
validate(document)
required = {'/v1/console/session','/v1/organizations','/v1/environments','/v1/fleet','/v1/environments/probe','/v1/environments/{env}/probe','/v1/environments/{env}/credentials','/v1/environments/{env}/jobs'}
required |= {'/v1/environments/{env}/' + resource for resource in ['queues', 'dlq', 'workers', 'schedules', 'workflows']}
required |= {'/v1/environments/{env}/' + resource + '/{id}/' + action for resource in ['queues', 'schedules'] for action in ['pause', 'resume']}
required.add('/v1/environments/{env}/dlq/{id}/redrive')
required |= {'/auth/login','/v1/licensing','/v1/licensing/checkout','/v1/licensing/portal','/v1/licensing/deployments','/v1/licensing/deployments/{id}/disable','/v1/licensing/authorization','/v1/licensing/authorizations','/oauth/token','/oauth/introspect','/oauth/revoke','/billing/stripe/webhook'}
required |= {'/v1/tenant/' + resource for resource in ['access','audit','security','settings','alerts']}
required |= {'/v1/environments/{env}/' + resource for resource in ['workflow-builds','workflow-archive','workflow-schedules']}
required |= {'/v1/tenant/access/{id}', '/v1/tenant/security/tokens', '/v1/tenant/security/tokens/{id}', '/v1/tenant/settings/environments/{id}', '/v1/tenant/alerts/{id}'}
assert required <= document['paths'].keys(), 'Contract is missing an implemented route'
identity_routes = {'/auth/login/mfa', '/auth/capabilities', '/auth/accounts', '/auth/mfa', '/auth/oidc/start', '/auth/oidc/callback', '/oauth/authorize', '/oauth/userinfo', '/v1/tenant/security/clients', '/v1/tenant/security/clients/{id}', '/v1/tenant/security/clients/{id}/rotate'}
identity_routes |= {'/auth/mfa/' + action for action in ['setup', 'enable', 'disable', 'recovery-codes']}
identity_routes |= {'/auth/' + action for action in ['password/forgot', 'password/reset', 'email/resend', 'email/verify']}
assert identity_routes <= document['paths'].keys(), 'Contract is missing an identity route'
count = sum(method in {'get','post','put','patch','delete','head','options'} for path in document['paths'].values() for method in path)
print(f'OpenAPI 3.1 contract valid: {count} operations')
