#!/usr/bin/env bash
# Sends the same requests, with the same API key, to production and to staging, and shows the answers side by side.
. "$(dirname "$0")/lib/common.sh"
s get deploy litellm >/dev/null 2>&1 || die "there is no staging. Run bash 2-staging.sh first"
ask_login; [ -n "$TEST_KEY" ] && [ -n "$TEST_MODEL" ] || die "this check needs an existing API key and a model"
say ""; say "Asking production ($OLD)..."; checks prod > state/production.txt 2> state/err || die "the checks did not run on production"
say "Asking staging ($NEW)..."; checks staging > state/staging.txt || die "the checks did not run on staging"
say ""; r=0; side state/production.txt production state/staging.txt staging || r=1
say ""; for w in production staging; do grep '^your API key' state/$w.txt | awk -F'\t' -v w=$w '{print "Your key on " w ": " $2 "  " $3}'; done
grep -q CONFIG_MODEL state/err && { r=1; look "this model comes from config.yaml, so it does not prove that the master key is right. Choose a model that was added in the UI"; }
n(){ awk -F'\t' '$1=="number of models"{print $2}' "state/$1.txt"; }; [ "$(n production)" != 0 ] && [ "$(n staging)" = 0 ] && look "staging has the models but can't open them, so its master key (or salt key) is not production's"
grep '^your API key' state/staging.txt | awk -F'\t' '{exit $2!=200}' || { r=1; look "your key did not get an answer from staging. The guide has the meaning of each number"; }
[ $r = 0 ] && { touch state/staging-ok; say ""; ok "the same API key works on staging. Next: bash 4-upgrade.sh"; } || { rm -f state/staging-ok; exit 1; }
