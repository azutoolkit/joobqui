#!/usr/bin/env python3
"""Exercise application rollback only; never performs destructive down migrations.
Use a disposable Compose deployment with prebuilt candidate and previous images.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--candidate', required=True)
    parser.add_argument('--previous', required=True)
    args = parser.parse_args()
    def deploy(image):
        env = dict(os.environ, JOOBQUI_IMAGE=image)
        subprocess.run(['docker', 'compose', 'up', '-d', '--no-deps', 'app'], cwd=ROOT, env=env, check=True)
        for _ in range(60):
            try:
                with urllib.request.urlopen('http://127.0.0.1:4000/health/ready', timeout=3) as response:
                    if response.status == 200:
                        break
            except OSError:
                time.sleep(1)
        else:
            raise RuntimeError('Application readiness failed during rollback exercise')
        output = subprocess.check_output(['docker', 'compose', 'exec', '-T', 'app', 'joobqui', 'doctor'], cwd=ROOT, env=env)
        assert json.loads(output)['schema'] == 'current'
        with urllib.request.urlopen('http://127.0.0.1:4000/ui/workflows', timeout=5) as response:
            assert response.status == 200
    try:
        deploy(args.previous)
    finally:
        deploy(args.candidate)
    print('Rollback smoke passed: previous image on expanded schema, nested SPA, forward deployment and readiness')

if __name__ == '__main__':
    main()
