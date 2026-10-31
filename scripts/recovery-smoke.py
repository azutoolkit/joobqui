#!/usr/bin/env python3
"""Restore a disposable Compose database and verify sealed-key recovery.
Run only in a disposable test deployment. Uses the integration image, not production.
Connection strings and key rings stay in Compose secret mounts.
"""
import json
from pathlib import Path
import secrets
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BASE = ['docker', 'compose', '-f', str(ROOT/'compose.yml'), '-f', str(ROOT/'deploy/compose.smoke.yml')]

def run(*args, **kwargs):
    return subprocess.run([*BASE, *args], cwd=ROOT, check=True, **kwargs)

def main():
    seeded = run('run', '--rm', '--no-deps', '-e', 'RECOVERY_MODE=seed', 'recovery', capture_output=True, text=True)
    fixture = json.loads(seeded.stdout)
    database = 'recovery_' + secrets.token_hex(8)
    created = False
    try:
        with tempfile.TemporaryFile() as backup:
            run('exec', '-T', 'postgres', 'pg_dump', '-U', 'joobqui', '-d', 'joobqui', '--format=custom', stdout=backup)
            backup.seek(0)
            run('exec', '-T', 'postgres', 'createdb', '-U', 'joobqui', database)
            created = True
            run('exec', '-T', 'postgres', 'pg_restore', '-U', 'joobqui', '-d', database, stdin=backup)
        run('run', '--rm', '--no-deps', '-e', 'RECOVERY_MODE=verify', '-e', 'RESTORE_DATABASE='+database,
            '-e', 'RECOVERY_ORGANIZATION='+fixture['organization_id'], '-e', 'RECOVERY_ENVIRONMENT='+fixture['environment_id'], 'recovery')
        print('Recovery smoke passed: custom-format backup, isolated restore, retained encryption keys, rotation, missing-key refusal')
    finally:
        if created:
            run('exec', '-T', 'postgres', 'dropdb', '-U', 'joobqui', database)

if __name__ == '__main__':
    main()
