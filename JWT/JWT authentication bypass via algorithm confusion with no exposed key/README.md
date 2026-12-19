# JWT authentication bypass via algorithm confusion with no exposed key
Note that this method is updated from the one I did in [the lab](https://github.com/MalikHettige/Bug-bounty-writeups/blob/main/JWT/labs/Lab%20-%20JWT%20authentication%20bypass%20via%20algorithm%20confusion%20with%20no%20exposed%20key.md). 

**Root cause:** server accepts HS256 tokens and reuses its RSA public key (meant only for RS256 verification) as the HMAC secret. No JWKS endpoint here, so the public key is recovered mathematically from 2 valid signatures instead of being handed to you.

## Setup
Save these in this folder:
- `forge_token.py` — forges an HS256 admin token from a key file
- `auto_alg_confusion.sh` — full automated chain (recover → test → forge → hit admin)
- `jwt_forgery.py` lives in: `[PATH_TO_RSA_SIGN2N]/standalone/jwt_forgery.py`

## Usage 
```
TARGET="[https://target_URL]"
TESTPATH="[/my-account?id=username]"
ADMINPATH="[/admin]"
TOKEN1="[fresh RS256 token #1]"
TOKEN2="[fresh RS256 token #2]"

bash auto_alg_confusion.sh "$TARGET" "$TESTPATH" "$ADMINPATH" "$TOKEN1" "$TOKEN2"
```

## Manual steps (if script fails)
1. Log in twice fresh → 2 RS256 tokens.
2. `cd [PATH_TO_RSA_SIGN2N]/standalone && python3 jwt_forgery.py token1 token2`
3. Send each unmodified "Tampered JWT" to `$TESTPATH` — the one returning 200 confirms the real key.
4. `python3 forge_token.py <confirmed_key.pem> --kid <kid> --iss <iss> --sub administrator`
5. Send result to `$ADMINPATH`.

## Gotchas
- Lab reset = new key = redo everything, don't mix tokens across instances.
- CRLF vs LF in the PEM breaks the signature even with the right key.
- TLS cert key ≠ JWT signing key on these labs (different technique, doesn't apply here).
- When it comes to real engagements, the value for `TESTPATH` and `ADMINPATH` could be different. So try to keep admin-specific endpoints and low-priv endpoints to test in mind!
