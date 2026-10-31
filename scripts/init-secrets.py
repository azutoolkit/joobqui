#!/usr/bin/env python3
"""Create local deployment secrets once. Never replace an existing key ring."""
import base64
import os
from pathlib import Path
import secrets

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
# Compose file-backed secrets are bind mounts; readable files inside a private
# directory work with the image's unprivileged UID without requiring host chown.
root.chmod(0o700)
for name in ['postgres_password', *values]:
    (root / name).chmod(0o444)
print('Secret files ready. Back up secrets/encryption_keys separately from PostgreSQL.')
