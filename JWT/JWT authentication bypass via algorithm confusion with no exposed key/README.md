# JWT authentication bypass via algorithm confusion with no exposed key
Note that this method is updated from the one I did in [the lab](https://github.com/MalikHettige/Bug-bounty-writeups/blob/main/JWT/labs/Lab%20-%20JWT%20authentication%20bypass%20via%20algorithm%20confusion%20with%20no%20exposed%20key.md). 

## Root cause
Same as standard alg-confusion: the server's JWT library doesn't pin verification to a fixed algorithm. It accepts an HS256 token and reuses whatever key it has loaded (meant only for RS256 verification) as the HMAC secret. The only difference from the "exposed key" variant: there's no JWKS endpoint handing you the RSA public key directly.

## How the public key is obtained here
Two valid RS256-signed tokens from the same server key let you mathematically recover the RSA modulus (n) via GCD, since `signature^e - padded_hash(message)` is always a multiple of n. Tool: `rsa_sign2n` (silentsignal), specifically `jwt_forgery.py`.

## Files
- `forge_token.py` — forges an HS256 token using a recovered/known public key PEM as the HMAC secret.
  Usage: `python3 forge_token.py <key_file.pem> --kid <kid> --iss <iss> --sub <sub> [--exp <exp>] [--extra '<json>']`
- `auto_alg_confusion.sh` — full automated chain: recover key candidates → test each → forge admin token → hit admin endpoint. See Notion (JWT Forgery page) for command format.

## Manual workflow
1. Log in twice (fresh logins, not reloads) to get 2 valid RS256 tokens.
2. From `rsa_sign2n/standalone/`, run `python3 jwt_forgery.py token1 token2` — outputs 2 candidate keys (x509, pkcs1 PEM) + an unmodified "Tampered JWT" per candidate.
3. Send each Tampered JWT (unmodified, same sub) to a known-authenticated endpoint (e.g. `/my-account?id=wiener`). Whichever returns 200 confirms the correct key file.
4. Run `forge_token.py <confirmed_key.pem> --kid <kid-from-real-token> --iss <iss-from-real-token> --sub administrator`.
5. Send the result to the admin-gated endpoint.

## Gotchas
- Lab/session resets invalidate all previously captured tokens and keys — redo the full chain fresh, don't mix tokens across instances.
- PEM byte-exactness matters for HS256 forging — CRLF vs LF mismatch between your extracted key and the server's internal serialization breaks the signature even with the right key.
- TLS-certificate public key reuse is a *different*, unrelated technique (works on real targets where TLS and JWT signing share a keypair) — doesn't apply here since this lab's TLS is centrally terminated by the platform, separate from the app's own JWT key.
