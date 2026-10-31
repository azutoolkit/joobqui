#!/usr/bin/env python3
"""Generate a vendor signing key and PUBLIC build-time trust ring. Never overwrite."""
import argparse,base64,json,os,re,subprocess
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--directory',default='secrets');p.add_argument('--key-id',default='license-v1');a=p.parse_args()
if not re.fullmatch(r'[A-Za-z0-9_-]{1,64}',a.key_id):raise SystemExit('Invalid key ID')
root=Path(a.directory);root.mkdir(parents=True,exist_ok=True,mode=0o700)
private=root/'license_signing_key';public=root/'license_public_key.pem';ring=root/'license_public_keys.json'
if any(x.exists() for x in [private,public,ring]):raise SystemExit('Signing files already exist; use a new directory for rotation')
previous=os.umask(0o077)
try:
 subprocess.run(['openssl','genpkey','-algorithm','RSA','-pkeyopt','rsa_keygen_bits:3072','-out',str(private)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
 subprocess.run(['openssl','pkey','-in',str(private),'-pubout','-out',str(public)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
 ring.write_text(json.dumps({a.key_id:public.read_text()}))
 # Docker mounts individual secret files; the parent remains private.
 private.chmod(0o444)
 print(json.dumps({'key_id':a.key_id,'private_key_file':str(private),'public_ring_file':str(ring),'PUBLIC_BUILD_ARGUMENT':base64.b64encode(ring.read_bytes()).decode()}))
finally:os.umask(previous)
