# 2FA Broken Logic — Brute-Force Script

Interactive brute-forcer for PortSwigger's "2FA broken logic" lab. Prompts for
all per-run values instead of requiring manual edits to the script.

## Usage

```
python brute_force_2fa.py
```

You'll be prompted for:

```
Lab URL (e.g. https://xxxx.web-security-academy.net): <your lab URL>
Your session cookie value: <your session cookie, after logging in as yourself>
Victim username [carlos]: <Enter for default, or type a different username>
Max concurrent workers [25]: <Enter for default, or a different thread count>
```

## What it does

1. Sends `GET {LAB_URL}/login2` with `verify=<victim>` to generate a 2FA code for the victim account.
2. Spins up a thread pool (`max_workers`) and brute-forces all 10,000 possible 4-digit codes (`0000`–`9999`) against `POST {LAB_URL}/login2`, still with `verify=<victim>`.
3. Stops on the first `302` response and prints the valid code.

## Root cause

The verification step trusts the `verify` cookie to decide whose account a submitted
code is checked against, without confirming that the session attempting verification
ever completed a valid login for that account. Combined with a 4-digit code space and
no rate limiting on `/login2`, this lets an attacker generate and brute-force a code
for any username.

## Real-world caution

This script fires up to 10,000 requests with no delay — fine against an isolated lab,
likely to trip a WAF or fraud-detection system against a live target. Before pointing
this at any real program: read the scope page for automated-testing/rate-limit rules,
and if unclear, do a single proof request plus a handful of manual wrong-code attempts
to confirm the lack of rate limiting instead of running the full sweep.

## (Full writeup)[https://github.com/MalikHettige/Bug-bounty-writeups/blob/main/authentication/labs/Lab%20-%202FA%20broken%20logic.md]
