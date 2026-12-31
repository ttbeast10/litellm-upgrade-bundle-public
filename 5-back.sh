#!/usr/bin/env bash
# The way back: 0 pods, the old version on the old database, and the same number of pods as before.
. "$(dirname "$0")/lib/common.sh"; [ -s state/back.json ] || die "4-upgrade.sh did not run from this folder, so there is nothing to go back from"
R=$(cat state/replicas); k scale deploy "$APP" --replicas=0 >/dev/null; k wait --for=delete pod -l "$SEL" --timeout=180s >/dev/null 2>&1; ok "0 pods"
k patch deploy "$APP" --type=json --patch-file state/back.json >/dev/null || die "could not change the Deployment"
k scale deploy "$APP" --replicas="$R" >/dev/null; wait_up k "$APP" 900 "$SEL" || die "the old version did not come up. These lines say why"
ask_login; checks prod > state/back.txt; say ""; side state/before.txt "before" state/back.txt "now, $OLD"; r=$?
say ""; say "LiteLLM is back on the old database. What was created after the upgrade is only in the database '$NEWDB'."; exit $r
