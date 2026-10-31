#!/usr/bin/env python3
"""Reject an empty/invalid public trust ring and never release the test signer."""
import base64,json,os,re,sys
from pathlib import Path
encoded=os.environ.get('LICENSE_PUBLIC_KEYS','')
try:
 raw=base64.b64decode(encoded,validate=True)
 if len(raw)>32768:raise ValueError()
 keys=json.loads(raw)
 if not isinstance(keys,dict) or not 1<=len(keys)<=8:raise ValueError()
 for kid,pem in keys.items():
  if not re.fullmatch(r'[A-Za-z0-9_-]{1,64}',kid) or not isinstance(pem,str) or not re.fullmatch(r'-----BEGIN PUBLIC KEY-----\r?\n[A-Za-z0-9+/=\r\n]+-----END PUBLIC KEY-----\s*',pem):raise ValueError()
 if '--release' in sys.argv:
  fixture=Path(__file__).resolve().parents[1]/'spec/fixtures/license_test_public.pem'
  normalized=lambda value:''.join(value.split())
  if any(normalized(pem)==normalized(fixture.read_text()) for pem in keys.values()):raise ValueError()
except Exception:raise SystemExit('Invalid license public trust ring, or test signing material selected for release')
print('Public license trust ring accepted; private signing keys were not read.')
