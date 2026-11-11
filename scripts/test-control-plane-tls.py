#!/usr/bin/env python3
"""Run control-plane specs against an isolated, real TLS/ACL Redis process.
Requires Crystal dependencies installed, openssl and a TLS-enabled redis-server.
PostgreSQL is selected explicitly with CONTROL_TEST_DATABASE_URL.
"""
import os
import signal
import sys
from pathlib import Path
import socket
import subprocess
import tempfile
import time


def main():
    if not os.environ.get('CONTROL_TEST_DATABASE_URL'):
        raise SystemExit('CONTROL_TEST_DATABASE_URL must name a disposable PostgreSQL database')
    with tempfile.TemporaryDirectory(prefix='joobqui-tls-') as directory:
        root = Path(directory)
        def run(*args):
            subprocess.run(args, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        run('openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', str(root/'ca.key'), '-out', str(root/'ca.crt'), '-days', '1', '-subj', '/CN=JoobQUI test CA')
        run('openssl', 'req', '-newkey', 'rsa:2048', '-nodes', '-keyout', str(root/'server.key'), '-out', str(root/'server.csr'), '-subj', '/CN=redis-test.example')
        (root/'extensions').write_text('subjectAltName=DNS:redis-test.example\nextendedKeyUsage=serverAuth\n')
        run('openssl', 'x509', '-req', '-in', str(root/'server.csr'), '-CA', str(root/'ca.crt'), '-CAkey', str(root/'ca.key'), '-CAcreateserial', '-out', str(root/'server.crt'), '-days', '1', '-extfile', str(root/'extensions'))
        (root/'users.acl').write_text('user default off\nuser worker on >fixture-pass ~* +auth +select +get +set +rpush +llen +lrange +eval +type +del +ping +hget +hset +zcard +zadd +zrange +zrevrange +zrem +zscore +exists +hexists +hsetnx +hdel +hincrby +sadd +sscan +scard +zcount +time +zremrangebyrank\nuser probe on >fixture-pass ~* +auth +select +info +config|get\nuser fixture-operator on >fixture-pass ~* +auth +select +config|set +save\n')
        with socket.socket() as reservation:
            reservation.bind(('127.0.0.1', 0))
            port = reservation.getsockname()[1]
        with (root/'redis.log').open('w') as log:
            process = subprocess.Popen(['redis-server','--bind','127.0.0.1','--port','0','--tls-port',str(port),'--tls-cert-file',str(root/'server.crt'),'--tls-key-file',str(root/'server.key'),'--tls-ca-cert-file',str(root/'ca.crt'),'--tls-auth-clients','no','--aclfile',str(root/'users.acl'),'--save','','--appendonly','no'], stdout=log,stderr=log,cwd=root)
            try:
                for _ in range(50):
                    if process.poll() is not None:
                        raise RuntimeError('TLS Redis fixture failed to start; use a TLS-enabled redis-server')
                    try:
                        with socket.create_connection(('127.0.0.1',port),timeout=.2):break
                    except OSError:time.sleep(.1)
                else:raise RuntimeError('TLS Redis fixture startup timed out')
                env = os.environ.copy()
                env.update(CONTROL_TLS_TEST='1',CONTROL_TLS_TEST_HOST='127.0.0.1',CONTROL_TLS_TEST_PORT=str(port),CONTROL_TLS_CA_FILE=str(root/'ca.crt'))
                # Without debug info and with two compiler threads, as the specs job does: this program holds the whole
                # control plane and the API, and the default build was killed for memory on a CI runner.
                print('compiling and running spec/control_plane (minutes, silent while compiling)',flush=True)
                result = subprocess.run(['crystal','spec','--no-debug','--threads','2','spec/control_plane'],env=env)
                if result.returncode < 0:
                    name = signal.Signals(-result.returncode).name
                    print(f'crystal spec was killed by {name}' + (' (out of memory, most likely)' if name == 'SIGKILL' else ''),file=sys.stderr,flush=True)
                    return 128 - result.returncode
                return result.returncode
            finally:
                process.terminate()
                try:process.wait(timeout=5)
                except subprocess.TimeoutExpired:process.kill();process.wait()

if __name__=='__main__':
    raise SystemExit(main())
