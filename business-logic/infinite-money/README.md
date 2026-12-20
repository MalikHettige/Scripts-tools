# Infinite Money / Business Logic Loop

Automates the repeatable profit cycle in PortSwigger's **"Infinite money logic flaw"**
lab: buy a gift card with a coupon applied to the discounted price (while the
redeemed gift-card value stays at face value), redeem the gift card, repeat
until store credit covers a target purchase (e.g. the leather jacket).

## The pattern this exploits (general, not lab-specific)

Any flow where:
1. A discount/coupon is applied to the **price you pay**, but
2. The **value you receive** (gift card, credit, points) is calculated off the
   **original**, undiscounted price,

...creates a net-positive loop: spend less than you get back, repeat.

This script is a **template**, not a drop-in tool. The exact flow will differ
per target — different endpoint names, different param names, different
coupon codes, different delivery mechanism for the credited value (email vs.
in-response vs. a separate API call). Expect to adapt it, not just run it.

## Placeholders / things to change per program

| What | Where it lives in this script | What to check on a new target |
|---|---|---|
| `LAB_URL` | input prompt | The target's base URL |
| `EXPLOIT_URL` | input prompt | Only applies to PortSwigger labs (simulated email). Real programs won't have this — the credited value usually comes back directly in a response instead. Remove the email-fetch step entirely for real targets and parse the code/value straight out of the relevant response. |
| `session` cookie name (`"session"`) | `session.cookies.set(...)` | Real apps may use a different cookie name, a Bearer token header, or both. Check your actual auth mechanism in Burp first. |
| `/cart`, `/cart/coupon`, `/cart/checkout`, `/gift-card` endpoint paths | throughout `buy_and_redeem_cycle()` | Will be completely different on a real target — pull exact paths/params from Burp proxy history before touching the script. |
| `productId=2` | `buy_and_redeem_cycle()` | Which product/SKU corresponds to the exploitable item (here, the gift card) is program-specific. |
| `SIGNUP30` coupon code | `buy_and_redeem_cycle()` | Whatever coupon/discount mechanism the real target exposes — may not even be a text code (could be a % param you control directly, which is an even bigger issue to report). |
| `Store credit:\s*\$(\d+...)` regex | `get_balance()` | Depends entirely on how the target renders balance — adjust to match their actual HTML/JSON. |
| `Your gift card code is:\s*\n*\s*([A-Za-z0-9]+)` regex | `buy_and_redeem_cycle()` | PortSwigger-specific email format. On a real target, this becomes whatever regex/JSON-path extracts the credited value from wherever it's returned. |
| success check (`status_code == 302`) | `buy_and_redeem_cycle()` | **Verify this against real Burp traffic first** — don't assume redirect = success. Some APIs return 200 with a JSON body for success and non-200 for failure, or vice versa. This bit me once: `requests` follows redirects by default, so without `allow_redirects=False` a real 302 success silently becomes a 200 and your success check breaks. |

## Workflow for adapting to a new target

1. Manually do ONE full cycle by hand in the browser with Burp proxying.
2. Pull the real request/response pairs from Burp history (methods, params, exact success/failure status codes and bodies — not guesses).
3. Rewrite the endpoint paths, param names, and the two regexes above to match.
4. Run with `TARGET_BALANCE` set just slightly above your current balance first, confirm one real cycle succeeds, THEN scale up the target.
5. Never leave `MAX_CYCLES` uncapped — always set a real safety limit so a bug in your script (or in the target's rate limiting) doesn't spam hundreds of requests for nothing.

## Usage (as written, for the PortSwigger lab)

```
python infinite_money_loop.py
```

Prompts for: lab URL, exploit-server URL, session cookie, target balance
(e.g. the jacket price), and a safety cap on cycles (default 500).

The script:
- Reads your current balance from `/my-account` automatically.
- Fetches the CSRF token once and reuses it across cycles (auto-refreshes and
  retries once if a cycle fails, in case the token rotated).
- Loops: add gift card to cart → apply coupon → checkout → read gift-card
  code from the exploit-server email client → redeem it → re-check balance.
- Stops when balance reaches the target, the safety cap is hit, or a cycle
  fails twice in a row.
- Prints a single updating progress line: `[i/cap] balance: $X / $target`.

**The lab only solves on actually purchasing the target item once balance is
sufficient — reaching the target balance is not the solve condition. Go buy
the item manually (or script that as a final step) after the loop finishes.**

## Root causes hit while building this (keep in mind for other targets)

- `requests.post()` follows redirects by default — always pass
  `allow_redirects=False` when you need to check the *raw* status code for a
  success/fail signal, or you'll silently see the post-redirect page's status
  instead.
- CSRF tokens aren't always per-request — check if yours is stable for the
  session before assuming you need to refetch it every cycle. Refetching when
  you don't need to roughly doubles your request count for no reason.
- A credited value (gift card code, discount code, referral bonus) is often
  delivered somewhere other than the immediate response — check for a
  separate "email"/notification/webhook endpoint before assuming the flow is
  broken.
