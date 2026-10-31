#!/usr/bin/env python3
"""Create disposable Compose TLS/ACL fixtures. Never used by production."""
from pathlib import Path
import subprocess
root = Path('.smoke-tls')
root.mkdir(mode=0o700, exist_ok=True)
for path in root.iterdir():
    if path.is_file():path.chmod(0o600)
def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
run('openssl','req','-x509','-newkey','rsa:2048','-nodes','-keyout',str(root/'ca.key'),'-out',str(root/'ca.crt'),'-days','1','-subj','/CN=JoobQUI CI CA')
run('openssl','req','-newkey','rsa:2048','-nodes','-keyout',str(root/'server.key'),'-out',str(root/'server.csr'),'-subj','/CN=redis-test.example')
(root/'extensions').write_text('subjectAltName=DNS:redis-test.example\nextendedKeyUsage=serverAuth\n')
run('openssl','x509','-req','-in',str(root/'server.csr'),'-CA',str(root/'ca.crt'),'-CAkey',str(root/'ca.key'),'-CAcreateserial','-out',str(root/'server.crt'),'-days','1','-extfile',str(root/'extensions'))
(root/'users.acl').write_text('user default off\nuser worker on >fixture-pass ~* +auth +select +get +strlen +set +rpush +llen +lrange +eval +type +del +ping +hget +hset +zcard +zadd +zrange +zrevrange +zrem +zscore +exists +hexists +hsetnx +hdel +hincrby +sadd +sscan +scard +zcount +time +zremrangebyrank\nuser probe on >fixture-pass ~* +auth +select +info +config|get\nuser fixture-operator on >fixture-pass ~* +auth +select +config|set +save\n')
for name in ['server.key','server.crt','ca.crt','users.acl']:
    (root/name).chmod(0o444)
print('Disposable TLS fixtures ready in .smoke-tls')
