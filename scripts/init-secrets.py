#!/usr/bin/env python3
"""Create local deployment secrets once. Never replace an existing key ring."""
import base64
import io
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tarfile

os.umask(0o077)
root = Path(__file__).resolve().parents[1] / 'secrets'
root.mkdir(mode=0o700, exist_ok=True)
password_path = root / 'postgres_password'
if not password_path.exists():
    with password_path.open('x') as f:
        f.write(secrets.token_hex(32) + '\n')
password = password_path.read_text().strip()
values = {
    'database_url': f'postgres://joobqui:{password}@postgres:5432/joobqui',
    'encryption_keys': 'primary:' + base64.b64encode(secrets.token_bytes(32)).decode(),
    'metrics_token': secrets.token_hex(32),
}
for name, value in values.items():
    path = root / name
    if not path.exists():
        with path.open('x') as f:
            f.write(value + '\n')

# Buildx Bake requires file-backed build secrets to reside inside the workspace
# context by default rather than /dev/null.
proxy_ca_path = root / 'proxy_ca'
if not proxy_ca_path.exists() or proxy_ca_path.stat().st_size == 0:
    ca_bundle = ''
    env_ca = os.environ.get('SSL_CERT_FILE') or os.environ.get('GIT_SSL_CAINFO') or os.environ.get('NODE_EXTRA_CA_CERTS')
    if env_ca and Path(env_ca).is_file():
        ca_bundle = Path(env_ca).read_text()
    elif shutil.which('security') and Path('/Library/Keychains/System.keychain').is_file():
        parts = []
        if Path('/etc/ssl/cert.pem').is_file():
            parts.append(Path('/etc/ssl/cert.pem').read_text())
        res = subprocess.run(
            ['security', 'find-certificate', '-a', '-p', '/Library/Keychains/System.keychain'],
            capture_output=True, text=True, check=False,
        )
        if res.returncode == 0 and 'BEGIN CERTIFICATE' in res.stdout:
            parts.append(res.stdout)
        ca_bundle = '\n'.join(parts)
    if proxy_ca_path.exists():
        proxy_ca_path.chmod(0o600)
    proxy_ca_path.write_text(ca_bundle)

token_path = root / 'github_token'
if not token_path.exists() or token_path.stat().st_size == 0:
    token = (os.environ.get('GITHUB_TOKEN') or os.environ.get('GH_TOKEN') or '').strip()
    if not token and shutil.which('gh'):
        res = subprocess.run(['gh', 'auth', 'token'], capture_output=True, text=True, check=False)
        if res.returncode == 0:
            token = res.stdout.strip()
    if token_path.exists():
        token_path.chmod(0o600)
    token_path.write_text((token + '\n') if token else '')

# Compose file-backed secrets are bind mounts; readable files inside a private
# directory work with the image's unprivileged UID without requiring host chown.
root.chmod(0o700)
for name in ['postgres_password', *values, 'proxy_ca', 'github_token']:
    (root / name).chmod(0o444)

if shutil.which('docker'):
    vol = 'joobqui_secrets_data'
    subprocess.run(
        [
            'docker', 'volume', 'create',
            '--label', 'com.docker.compose.project=joobqui',
            '--label', 'com.docker.compose.volume=secrets_data',
            vol,
        ],
        capture_output=True, check=False,
    )
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode='w') as tar:
        for name in ['postgres_password', *values]:
            data = (root / name).read_bytes()
            info = tarfile.TarInfo(name=name)
            info.size = len(data)
            info.mode = 0o444
            info.uid = 0
            info.gid = 0
            tar.addfile(info, io.BytesIO(data))
    subprocess.run(
        ['docker', 'run', '--rm', '-i', '-v', f'{vol}:/run/secrets', 'postgres:17.9-alpine', 'tar', '-xf', '-', '-C', '/run/secrets'],
        input=buf.getvalue(), capture_output=True, check=False,
    )

print('Secret files ready. Back up secrets/encryption_keys separately from PostgreSQL.')
