#!/usr/bin/env bash
# ============================================================
# recon.sh — single-command recon pass (BBH-Linux)
# Usage:   ./recon.sh [--dry-run] [--interactive] target.com
# Phases:  1 subdomains -> resolve -> live -> screenshots
#          2 exposure checks (.git, source maps via nuclei + manual probe)
#          3 site mapping (katana + gau)
#          4 coverage sweep (nuclei exposure/misconfig, arjun)
#          5 JS bundles (download, beautify, LinkFinder, SecretFinder,
#            api-path / secret / feature-flag greps, .map exposure)
# Runs unattended by default. --interactive restores y/n gates.
# ============================================================

set -uo pipefail   # NOT -e: one tool failing must not kill the run

# ---- EDIT THESE PATHS ONCE ----
LINKFINDER="${LINKFINDER:-$HOME/tools/LinkFinder/linkfinder.py}"
SECRETFINDER="${SECRETFINDER:-$HOME/tools/SecretFinder/SecretFinder.py}"
THREADS="${THREADS:-20}"
UA="${UA:-Mozilla/5.0 (X11; Linux x86_64) recon-malik}"
WORDLIST="${WORDLIST:-$HOME/combined.txt}"
GOBUSTER_EXT="${GOBUSTER_EXT:-php,txt,bak,zip}"

DRY_RUN=0; INTERACTIVE=0
while [[ $# -gt 0 && "$1" == --* ]]; do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --interactive) INTERACTIVE=1 ;;
        *) echo "Unknown flag: $1"; exit 1 ;;
    esac
    shift
done

TARGET="${1:-}"
[[ -z "$TARGET" ]] && { echo "Usage: $0 [--dry-run] [--interactive] target.com"; exit 1; }
TARGET="${TARGET#http://}"; TARGET="${TARGET#https://}"; TARGET="${TARGET%%/*}"

OUTDIR="recon-$TARGET-$(date +%Y%m%d-%H%M)"
mkdir -p "$OUTDIR"/{js-bundles,screenshots}
cd "$OUTDIR" || exit 1
LOG="run.log"

log()  { echo "$*" | tee -a "$LOG"; }
cnt()  { [[ -f "$1" ]] && wc -l < "$1" | tr -d ' ' || echo 0; }
run()  { # run "description" cmd...
    local desc="$1"; shift
    if [[ $DRY_RUN -eq 1 ]]; then log "    [DRY-RUN] $*"; return 0; fi
    "$@" 2>>"$LOG" || log "    [!] $desc failed (exit $?) — see $LOG"
}
gate() {
    [[ $INTERACTIVE -eq 0 ]] && return 0
    read -rp "$1 (y/n) " a; [[ "$a" == "y" ]] || { log "Stopped by user."; exit 0; }
}
need() { command -v "$1" >/dev/null 2>&1 || { log "    [!] missing: $1"; MISSING=1; }; }

# ---- preflight ----
MISSING=0
for t in subfinder assetfinder dnsx httpx katana gau nuclei arjun gowitness gobuster js-beautify curl; do need "$t"; done
[[ -f "$WORDLIST" ]] || log "    [!] wordlist not at $WORDLIST (set WORDLIST=...) — gobuster phase will skip"
[[ -f "$LINKFINDER" ]]   || log "    [!] LinkFinder not at $LINKFINDER (set LINKFINDER=...)"
[[ -f "$SECRETFINDER" ]] || log "    [!] SecretFinder not at $SECRETFINDER (set SECRETFINDER=...)"
# Python 'httpx' CLI shadows ProjectDiscovery httpx on many distros
if command -v httpx >/dev/null && ! httpx -version 2>&1 | grep -qi projectdiscovery; then
    log "    [!] 'httpx' on PATH is NOT ProjectDiscovery's. Fix PATH (~/go/bin first)."
fi
[[ $MISSING -eq 1 && $DRY_RUN -eq 0 ]] && log "    Missing tools will be skipped."

: > subs.txt; : > resolved.txt; : > live.txt; : > live_urls.txt
: > crawled.txt; : > urls.txt; : > js_urls.txt; : > exposures.txt

# ============================================================
log ""; log "=== PHASE 1: RECON ($TARGET) ==="
run subfinder subfinder -d "$TARGET" -all -silent -o subs_sf.txt
run assetfinder bash -c "assetfinder --subs-only '$TARGET' > subs_af.txt"
cat subs_sf.txt subs_af.txt 2>/dev/null | grep -iE "(^|\.)${TARGET//./\\.}$" | sort -u > subs.txt
echo "$TARGET" >> subs.txt; sort -u subs.txt -o subs.txt
log "    -> $(cnt subs.txt) subdomains"

run dnsx dnsx -l subs.txt -silent -o resolved.txt
log "    -> $(cnt resolved.txt) resolving"

run httpx httpx -l resolved.txt -silent -sc -title -td -fr -t "$THREADS" -H "User-Agent: $UA" -o live.txt
awk '{print $1}' live.txt | sort -u > live_urls.txt
log "    -> $(cnt live_urls.txt) live hosts"

if command -v gowitness >/dev/null && [[ -s live_urls.txt ]]; then
    # gowitness v3 syntax; v2 fallback
    run gowitness bash -c "gowitness scan file -f live_urls.txt -s screenshots/ --threads $THREADS 2>/dev/null || gowitness file -f live_urls.txt -P screenshots/"
fi
gate "Continue to exposure checks?"

# ============================================================
log ""; log "=== PHASE 2: EXPOSURE CHECKS (.git / env / backups) ==="
if [[ $DRY_RUN -eq 0 ]]; then
    while read -r u; do
        for p in /.git/config /.git/HEAD /.env /.DS_Store; do
            body=$(curl -sk -m 8 -A "$UA" "$u$p") || continue
            case "$p" in
                /.git/config) grep -q '\[core\]' <<<"$body" && log "    [GIT EXPOSED] $u$p" && echo "GIT $u$p" >> exposures.txt ;;
                /.git/HEAD)   grep -q '^ref: refs/' <<<"$body" && log "    [GIT EXPOSED] $u$p" && echo "GIT $u$p" >> exposures.txt ;;
                /.env)        grep -qE '^[A-Z_]+=.' <<<"$body" && log "    [ENV EXPOSED] $u$p" && echo "ENV $u$p" >> exposures.txt ;;
                /.DS_Store)   head -c 8 <<<"$body" | grep -q 'Bud1' && log "    [DS_STORE] $u$p" && echo "DSSTORE $u$p" >> exposures.txt ;;
            esac
        done
    done < live_urls.txt
else
    log "    [DRY-RUN] would probe .git/config, .git/HEAD, .env, .DS_Store on each live host"
fi
log "    -> $(cnt exposures.txt) exposures (content-verified, not just 200)"
gate "Continue to site mapping?"

# ============================================================
log ""; log "=== PHASE 3: SITE MAPPING ==="
run katana katana -list live_urls.txt -d 3 -jc -kf all -silent -c "$THREADS" -H "User-Agent: $UA" \
    -cs "(^|\.)${TARGET//./\\.}$" -o crawled_raw.txt
grep -iE "(^|\.)${TARGET//./\\.}(/|:|$)" crawled_raw.txt 2>/dev/null > crawled.txt
run gau bash -c "gau --subs --threads 5 '$TARGET' | grep -iE '(^https?://)([a-z0-9.-]*\.)?${TARGET//./\\.}(/|:|$)' > urls.txt"
cat crawled.txt urls.txt 2>/dev/null | sort -u > all_urls.txt
log "    -> $(cnt crawled.txt) crawled, $(cnt urls.txt) historical, $(cnt all_urls.txt) total unique"
log "    [MANUAL] check /swagger.json /api-docs /openapi.json /graphql introspection"
log "    [MANUAL] ffuf only after scope check: ffuf -u https://HOST/FUZZ -w wordlist.txt -o ffuf.json"
log "    [MANUAL] unauthenticated access to authed endpoints: open login page, read page source + Network"
log "             tab (All) on the .js it loads, look for endpoints like /Account/UpdatePwd?username="
gate "Continue to coverage sweep?"

# ---- Directory enumeration (gobuster) ----
log ""; log "--- Directory enumeration (gobuster) ---"
: > gobuster.txt
if [[ $DRY_RUN -eq 1 ]]; then
    log "    [DRY-RUN] would run gobuster per live host with -x $GOBUSTER_EXT"
elif [[ -f "$WORDLIST" && -s live_urls.txt ]]; then
    while read -r u; do
        h=$(echo "$u" | sed -E 's#https?://##; s#/.*##')
        log "    gobuster: $u"
        run gobuster gobuster dir -u "$u" -w "$WORDLIST" -x "$GOBUSTER_EXT" -t "$THREADS" --timeout 15s -q -o "gobuster_${h}.txt"
        cat "gobuster_${h}.txt" 2>/dev/null >> gobuster.txt
    done < live_urls.txt
    log "    -> $(cnt gobuster.txt) raw hits across hosts (gobuster_<host>.txt per host)"
    log "    [NOTE] a 403 means the path exists but access is denied — note it, don't assume dead end"
    log "    [NOTE] writable+web-accessible dirs (/images/, /uploads/) matter for info-disclosure AND"
    log "           as a command-injection output-redirection target"
else
    log "    -> skipped (no wordlist at $WORDLIST, or no live hosts)"
fi

# ============================================================
log ""; log "=== PHASE 4: COVERAGE SWEEP ==="
run nuclei nuclei -l live_urls.txt -tags exposure,config,git,misconfig,token -severity low,medium,high,critical -silent -o nuclei_exposure.txt
log "    -> $(cnt nuclei_exposure.txt) nuclei hits — VERIFY MANUALLY"
# Arjun on endpoints with paths/params, not bare roots (bare roots ~ waste)
grep -E '\?|/api/|\.php|\.aspx?' all_urls.txt 2>/dev/null | sed 's/?.*//' | sort -u | head -200 > arjun_targets.txt
[[ -s arjun_targets.txt ]] || cp live_urls.txt arjun_targets.txt
run arjun arjun -i arjun_targets.txt -oT arjun_results.txt --stable
log "    -> arjun: $(cnt arjun_results.txt) lines"
gate "Continue to JS analysis?"

# ============================================================
log ""; log "=== PHASE 5: JS BUNDLES ==="
grep -oiE 'https?://[^"'"'"' <>]+\.js(\?[^"'"'"' <>]*)?' all_urls.txt 2>/dev/null \
    | sed 's/?.*//' | sort -u > js_urls.txt
log "    -> $(cnt js_urls.txt) JS URLs"

: > sourcemaps.txt; : > js_index.txt
if [[ $DRY_RUN -eq 1 ]]; then
    log "    [DRY-RUN] would download, beautify, LinkFinder/SecretFinder each bundle, probe .map"
elif [[ -s js_urls.txt ]]; then
    i=0
    while read -r js; do
        i=$((i+1)); f="js-bundles/b$i.js"
        code=$(curl -sk -m 15 -A "$UA" -o "$f" -w '%{http_code}' "$js")
        if [[ "$code" != "200" || ! -s "$f" ]] || head -c 200 "$f" | grep -qi '<html'; then rm -f "$f"; continue; fi
        echo "b$i.js  $js" >> js_index.txt
        js-beautify "$f" > "js-bundles/b${i}_pretty.js" 2>/dev/null || cp "$f" "js-bundles/b${i}_pretty.js"
        # source map: check header ref first, then .map; verify JSON content
        mapurl="$js.map"
        ref=$(tail -c 300 "$f" | grep -oE 'sourceMappingURL=[^ ]+' | cut -d= -f2)
        [[ -n "$ref" && "$ref" != data:* ]] && { [[ "$ref" == http* ]] && mapurl="$ref" || mapurl="${js%/*}/$ref"; }
        if curl -sk -m 10 -A "$UA" "$mapurl" | head -c 200 | grep -q '"sources"'; then
            log "    [SOURCEMAP EXPOSED] $mapurl"; echo "$mapurl" >> sourcemaps.txt
        fi
    done < js_urls.txt
    log "    -> $(cnt js_index.txt) bundles saved (index: js_index.txt), $(cnt sourcemaps.txt) source maps"

    : > endpoints_raw.txt; : > secretfinder.txt
    for p in js-bundles/*_pretty.js; do
        [[ -f "$LINKFINDER" ]]   && python3 "$LINKFINDER" -i "$p" -o cli 2>>"$LOG" | sed "s|^|$(basename "$p")\t|" >> endpoints_raw.txt
        [[ -f "$SECRETFINDER" ]] && python3 "$SECRETFINDER" -i "$p" -o cli 2>>"$LOG" | sed "s|^|$(basename "$p")\t|" >> secretfinder.txt
    done
    cut -f2- endpoints_raw.txt | sort -u > endpoints_deduped.txt

    cat js-bundles/*_pretty.js > /tmp/_alljs_$$ 2>/dev/null
    grep -oE '["'"'"'`]/[a-zA-Z0-9_/.-]*(api|admin|internal|graphql|v[0-9]+)[a-zA-Z0-9_/.{}:-]*["'"'"'`]' /tmp/_alljs_$$ \
        | tr -d "\"'\`" | sort -u > api_paths.txt
    grep -oiE '(api[_-]?key|secret|token|bearer|password|aws_access|client_secret)["'"'"' ]*[:=]["'"'"' ]*[A-Za-z0-9_./+=-]{12,}' /tmp/_alljs_$$ \
        | sort -u > potential_secrets.txt
    grep -oE 'AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|sk_live_[0-9a-zA-Z]{24,}|gh[pousr]_[A-Za-z0-9]{36,}|xox[baprs]-[0-9A-Za-z-]{10,}' /tmp/_alljs_$$ \
        | sort -u >> potential_secrets.txt
    grep -oiE '\b(enable|disable|feature|flag|beta|experiment|isadmin|internal)[A-Za-z0-9_]{2,}' /tmp/_alljs_$$ \
        | sort -u > feature_flags.txt
    rm -f /tmp/_alljs_$$
    log "    -> $(cnt endpoints_deduped.txt) endpoints, $(cnt api_paths.txt) api paths, $(cnt potential_secrets.txt) secret candidates, $(cnt feature_flags.txt) flags"
else
    log "    -> No JS found. Check DevTools Network tab on key pages."
fi

# ============================================================
log ""; log "=== DONE: $(pwd) ==="
log "  HIGH-SIGNAL FIRST: exposures.txt  sourcemaps.txt  potential_secrets.txt  nuclei_exposure.txt  gobuster.txt"
log "  THEN:              api_paths.txt  endpoints_deduped.txt  feature_flags.txt  arjun_results.txt"
log "  Errors:            $LOG"
log ""
log "=== CHECKLIST — work through before moving to auth/account-creation phase ==="
log "  [ ] live.txt: confirm every host is in-program-scope; drop any that aren't"
log "  [ ] manually check /swagger.json /api-docs /openapi.json /graphql on each live host"
log "  [ ] review crawled.txt / all_urls.txt for admin paths, old API versions, internal-looking endpoints"
log "  [ ] review gobuster_<host>.txt — note every 403 (exists, access denied) and writable web dirs"
log "  [ ] decide on ffuf — check program scope first, then run manually if allowed"
log "  [ ] endpoints_raw.txt / secretfinder.txt — review linkfinder/secretfinder hits for endpoints + secrets"
log "  [ ] MANUALLY read js-bundles/*_pretty.js yourself — esp. API client/service/fetch()/axios wrappers"
log "      (this step finds what nothing automated does)"
log "  [ ] unauthenticated-access check: login page source + Network tab (All) on its .js,"
log "      look for endpoints like /Account/UpdatePwd?username="
log "  [ ] log every finding (endpoints, admin paths, secrets, flags) into your methodology/target notes"
[[ $DRY_RUN -eq 1 ]] && log "[DRY-RUN] nothing real ran."
exit 0
