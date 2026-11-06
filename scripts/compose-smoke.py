#!/usr/bin/env python3
"""Reference-deployment smoke check; run only against a disposable Compose project.
Requires prebuilt JOOBQUI_IMAGE and JOOBQUI_INTEGRATION_IMAGE. No shard credentials
are needed at runtime. Positive Redis paths use the separate test-only artifact.
"""
import json, os, secrets, subprocess, time, urllib.parse, urllib.request, urllib.error
from pathlib import Path
root = Path(__file__).resolve().parents[1]
os.chdir(root)
os.environ.setdefault('JOOBQUI_AUTH_ISSUER', 'https://identity.joobqui.internal')
base = ['docker','compose','-f','compose.yml','-f','deploy/compose.authly.yml']
replica = 'joobqui-smoke-replica'
private = root/'secrets'/'smoke_credential'
def run(*args, capture=False):
    return subprocess.run([*base,*args],check=True,capture_output=capture,text=True).stdout
def request(port,path,token=None,cookie=None,method=None):
    headers={'Authorization':'Bearer '+token} if token else {}
    if cookie:headers.update({'Cookie':cookie,'X-Requested-With':'joobqui'})
    try:
        with urllib.request.urlopen(urllib.request.Request(f'http://127.0.0.1:{port}{path}',headers=headers,method=method),timeout=5) as response:return response.status,response.read()
    except urllib.error.HTTPError as error:return error.code,error.read()
def browser_session(email,password,organization_id):
    payload=json.dumps({'email':email,'password':password,'organization_id':organization_id}).encode()
    req=urllib.request.Request('http://127.0.0.1:4000/auth/login',data=payload,headers={'Content-Type':'application/json','X-Requested-With':'joobqui'})
    with urllib.request.urlopen(req,timeout=5) as response:
        cookie=response.headers['Set-Cookie'].split(';')[0]
        assert b'token' not in response.read()
        return cookie
def machine_token(client_id,client_secret):
    body=urllib.parse.urlencode({'grant_type':'client_credentials','client_id':client_id,'client_secret':client_secret,'scope':'console:read console:write'}).encode()
    req=urllib.request.Request('http://127.0.0.1:4000/oauth/token',data=body,headers={'Content-Type':'application/x-www-form-urlencoded'})
    with urllib.request.urlopen(req,timeout=5) as response:
        return json.loads(response.read())['access_token']

def ready(port):
    for _ in range(60):
        try:
            if request(port,'/health/ready')[0]==200:return
        except OSError:pass
        time.sleep(1)
    raise RuntimeError(f'application on {port} did not become ready')
subprocess.run([*base,'-f','deploy/compose.smoke.yml','rm','-f','-s','-v','tls-fixture'],check=True,stdout=subprocess.DEVNULL)
subprocess.run(['python3','scripts/init-smoke-tls.py'],check=True)
# init-secrets refuses to overwrite existing deployment credentials.
if not (root/'secrets/database_url').exists():subprocess.run(['python3','scripts/init-secrets.py'],check=True)
if not (root/'secrets/authly/signing_key.pem').exists():subprocess.run(['python3','scripts/init-authly-signing.py'],check=True)
if not (root/'secrets/identity_encryption_key').exists():
    (root/'secrets/identity_encryption_key').write_text(secrets.token_hex(32)+'\n')
(root/'secrets/authly').chmod(0o755)
for p in [root/'secrets/authly/signing_key.pem',root/'secrets/authly/public_keys.json',root/'secrets/identity_encryption_key']:p.chmod(0o444)
try:
    run('up','-d','--no-build');ready(4000)
    password=secrets.token_urlsafe(24)
    private.write_text(password);private.chmod(0o444)
    slug='release-smoke-'+secrets.token_hex(4)
    email=slug+'@example.test'
    bootstrap=json.loads(run('run','--rm','--no-deps','-v',f'{private}:/run/bootstrap:ro','-e','JOOBQUI_BOOTSTRAP_PASSWORD_FILE=/run/bootstrap','app','bootstrap',slug,'Release smoke',email,'release-smoke',capture=True))
    run('exec','-T','postgres','psql','-U','joobqui','-d','joobqui','-c',f"UPDATE accounts SET email_verified=true WHERE id={int(bootstrap['account_id'])}")
    client=json.loads(run('run','--rm','--no-deps','app','client-create','release-smoke','console:read console:write',bootstrap['organization_id'],str(bootstrap['account_id']),capture=True))
    token=machine_token(client['client_id'],client['client_secret'])
    assert request(4000,'/v1/organizations',token)[0]==200
    assert request(4000,'/ui/workflows')[0]==200
    assert request(4000,'/api/v1/jobs')[0]==404
    run('run','-d','--no-deps','--name',replica,'-p','127.0.0.1:4001:4000','app','serve');ready(4001)
    assert request(4001,'/v1/organizations',token)[0]==200
    cookie=browser_session(email,password,bootstrap['organization_id'])
    assert request(4000,'/v1/organizations',cookie=cookie)[0]==200
    assert request(4001,'/v1/organizations',cookie=cookie)[0]==200
    assert request(4000,'/v1/console/session',cookie=cookie,method='DELETE')[0]==200
    assert request(4001,'/v1/organizations',cookie=cookie)[0]==401
    assert request(4001,'/v1/organizations',token)[0]==200
    cookie=browser_session(email,password,bootstrap['organization_id'])
    # Shared PostgreSQL throttle (license status: 30 a minute per account), even when alternating between replicas.
    statuses=[request(4000+i%2,'/v1/licensing',token)[0] for i in range(32)]
    assert statuses.count(200)==30 and statuses.count(429)==2, statuses
    exists=run('exec','-T','postgres','psql','-U','joobqui','-d','joobqui','-Atc',"SELECT 1 FROM pg_database WHERE datname='joobqui_integration'",capture=True).strip()
    if not exists:run('exec','-T','postgres','createdb','-U','joobqui','joobqui_integration')
    subprocess.run([*base,'-f','deploy/compose.smoke.yml','run','--rm','integration'],check=True)
    run('restart','app');ready(4000)
    assert request(4000,'/v1/organizations',token)[0]==200
    assert request(4000,'/v1/organizations',cookie=cookie)[0]==200
    run('exec','-T','app','joobqui','doctor')
    run('run','--rm','--no-deps','app','client-revoke',client['client_id'],bootstrap['organization_id'])
    run('run','--rm','--no-deps','app','sessions-revoke-all')
    assert request(4000,'/v1/organizations',token)[0]==401
    assert request(4001,'/v1/organizations',token)[0]==401
    assert request(4000,'/v1/organizations',cookie=cookie)[0]==401
    assert request(4001,'/v1/organizations',cookie=cookie)[0]==401
    print('Compose smoke passed: bootstrap, two replicas, shared throttling/revocation, real TLS onboarding/enqueue/rotation, restart and health')
finally:
    private.unlink(missing_ok=True)
    subprocess.run(['docker','rm','-f',replica],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
