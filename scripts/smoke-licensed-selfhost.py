#!/usr/bin/env python3
"""Check a production licensed image using DISPOSABLE PostgreSQL/Redis fixtures.

Runs migrations on the explicitly selected database. Never use customer fixtures.
Connection strings are read from files, mounted as secrets, and never printed.
"""
import argparse
import json
from pathlib import Path
import secrets
import subprocess
import tempfile
import time
import urllib.error
import urllib.request


def docker(*args, check=True):
    result = subprocess.run(['docker', *args], capture_output=True, text=True)
    if check and result.returncode:
        raise RuntimeError('Docker smoke operation failed; inspect the disposable fixture configuration')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image', required=True)
    parser.add_argument('--network', required=True)
    parser.add_argument('--database-url-file', type=Path, required=True)
    parser.add_argument('--redis-url-file', type=Path, required=True)
    args = parser.parse_args()
    version = json.loads(docker('run', '--rm', args.image, './joobqui', 'version').stdout)
    assert version['license_mode'] == 'authly' and version['license_trust'] == 'oidc_jwks'
    assert version['licensing'] == 'required' and version['authentication'] == 'saas'
    config = json.loads(docker('image', 'inspect', args.image).stdout)[0]['Config']
    assert config['User'] in ('10001', '10001:10001'), 'Image must run as the application user'
    assert docker('run', '--rm', '--entrypoint', '/bin/sh', args.image,
                  '-c', '! command -v node >/dev/null').returncode == 0
    name = 'joobqui-license-smoke-' + secrets.token_hex(4)
    with tempfile.TemporaryDirectory(prefix='joobqui-license-smoke-') as directory:
        root = Path(directory)
        values = {
            'DATABASE_URL': args.database_url_file.read_text().strip(),
            'REDIS_URL': args.redis_url_file.read_text().strip(),
            'SESSION_SECRET': secrets.token_hex(32),
            'JOOBQUI_SAAS_CLIENT_SECRET': secrets.token_hex(32),
        }
        base = ['run', '--rm', '--network', args.network, '--read-only',
                '--tmpfs', '/tmp:size=16m,noexec,nosuid', '--cap-drop', 'ALL',
                '--security-opt', 'no-new-privileges:true', '-e', 'JOOBQ_ENV=test']
        for key, value in values.items():
            path = root / key.lower()
            path.write_text(value)
            path.chmod(0o444)
            target = '/run/secrets/' + key.lower()
            base.extend(['-v', f'{path}:{target}:ro', '-e', f'{key}_FILE={target}'])
        missing = docker(*base, args.image, check=False)
        assert missing.returncode and 'missing_joobqui_saas_issuer' in missing.stderr + missing.stdout
        docker(*base, args.image, './joobqui', 'migrate')
        settings = [
            '-e', 'JOOBQUI_SAAS_ISSUER=https://console.example',
            '-e', 'JOOBQUI_PUBLIC_ORIGIN=https://queues.example',
            '-e', 'JOOBQUI_SAAS_ORGANIZATION_ID=11111111-1111-4111-8111-111111111111',
            '-e', 'JOOBQUI_SAAS_CLIENT_ID=22222222-2222-4222-8222-222222222222',
        ]
        try:
            docker(*base, '-d', '--name', name, '-p', '127.0.0.1::4000', *settings, args.image)
            port = int(docker('port', name, '4000/tcp').stdout.strip().rsplit(':', 1)[1])

            def request(path, headers=None):
                req = urllib.request.Request(f'http://127.0.0.1:{port}{path}', headers=headers or {})
                try:
                    with urllib.request.urlopen(req, timeout=10) as response:
                        return response.status, response.read().decode()
                except urllib.error.HTTPError as error:
                    return error.code, error.read().decode()

            for _ in range(60):
                try:
                    if request('/api/v1/license')[0] == 200:
                        break
                except OSError:
                    pass
                time.sleep(.25)
            else:
                raise RuntimeError('Licensed runtime did not become reachable')
            for path in ['/api/v1/queues', '/api/v1/workflows', '/api/v1/stream', '/api/v1/export/jobs', '/metrics']:
                status, body = request(path, {'Authorization': 'Bearer legacy-environment-token', 'Cookie': 'joobqui.session=old-session'})
                assert status == 401 and 'saas_login_required' in body, path
            assert request('/api/v1/queues', {'Cookie': 'joobqui.saas=' + 'a' * 64})[0] == 503
            status, body = request('/api/v1/capabilities')
            capabilities = json.loads(body)
            assert status == 200 and capabilities['sign_up'] == 'closed'
            assert capabilities['sso']['name'] == 'JoobQUI SaaS'
            status, body = request('/ui/login')
            assert status == 200 and 'html' in body.lower()
            print(json.dumps({'licensed_image': args.image, 'live_pinned_trust': True,
                              'non_root_read_only': True, 'node_free': True,
                              'migration': True, 'legacy_access_refused': True,
                              'issuer_outage_refused': True, 'shared_login_page': True}))
        finally:
            docker('rm', '-f', name, check=False)


if __name__ == '__main__':
    main()
