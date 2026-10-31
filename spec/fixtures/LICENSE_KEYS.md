These RSA files are **public test fixtures**, including the private key. They sign
only synthetic licensing assertions in specs and CI test artifacts. Release
validation rejects this public key. Production signing material belongs in an
operator secret manager and is never read from this directory.
