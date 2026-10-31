#!/usr/bin/env python3
"""Create a separate Authly signing key and public verifier ring; never overwrite."""
import argparse
import json
import os
import re
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--directory', default='secrets/authly')
parser.add_argument('--key-id', default='identity-v1')
args = parser.parse_args()
if not re.fullmatch(r'[A-Za-z0-9_-]{1,64}', args.key_id):
    raise SystemExit('Invalid key ID')
root = Path(args.directory)
root.mkdir(parents=True, exist_ok=True, mode=0o700)
private, public, ring = (root / name for name in ['signing_key.pem', 'public_key.pem', 'public_keys.json'])
if any(path.exists() for path in [private, public, ring]):
    raise SystemExit('Files already exist; generate rotations in a new directory')
previous = os.umask(0o077)
try:
    subprocess.run(['openssl', 'genpkey', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:3072', '-out', str(private)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    subprocess.run(['openssl', 'pkey', '-in', str(private), '-pubout', '-out', str(public)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    ring.write_text(json.dumps({args.key_id: public.read_text()}))
    print(json.dumps({'key_id': args.key_id, 'signing_key_file': str(private), 'public_keys_file': str(ring)}))
finally:
    os.umask(previous)
