# Test certificates and server setup (test.sh)

Made for BinX's TLS tests only. **They protect nothing**: the private keys here are public on purpose, and the certificates are trusted only by `ca.pem`, a test certificate authority whose own private key was deleted after signing them, so nothing else can ever be signed with it. Never trust `ca.pem` outside these tests.

| File | What it is |
|---|---|
| `ca.pem` | "BinX Test CA" (valid until 2126) |
| `server.pem`, `server.key` | ECDSA P-256 certificate for `localhost` and `127.0.0.1` |
| `client.pem`, `client.key` | A self-signed client certificate, sent when a test sets `cert=` and `key=` |
| `stranger-ca.pem` | Another certificate authority, that signed none of them |

`users.acl` sets up the test server's users, with throwaway passwords: `default` (password `secret`), `app` (a password with characters that must be escaped in an address) and `reader` (allowed only a few commands, for the permission tests).
