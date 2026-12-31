#!/usr/bin/env bash
# The upgrade of production: 0 pods, a copy into a new database, the new tag, 1 pod, and the checks. The old database is only read.
. "$(dirname "$0")/lib/common.sh"; . lib/copy.sh; facts; PGE=$(pgenv)
[ "$F_VERSION" = "$NEW" ] && die "production already runs $NEW"
[ "$F_DBLIT" = 1 ] && die "the database address is written inside config.yaml. Move it to the DATABASE_URL variable, restart LiteLLM, and run this again"
[ "$F_DB" = "$NEWDB" ] && die "the database is already called '$NEWDB'"
[ -e state/staging-ok ] || look "3-compare.sh did not pass yet. You can go on, because the old database is your way back"
ask_login; say ""; say "Running the checks before the upgrade..."; checks prod > state/before.txt || die "the checks did not run"; cut -f1,2 state/before.txt | sed 's/^/      /'
R=$(k get deploy "$APP" -o jsonpath='{.spec.replicas}'); say ""
say "From here LiteLLM is down until the end, usually a few minutes. Deployment $NS/$APP, $R pod(s) now."
read -r -p "Type  upgrade  to start: " a; [ "$a" = upgrade ] || die "nothing was changed"
echo "{\"deploy\":$(k get deploy "$APP" -o json),\"container\":\"$C\",\"image\":\"$IMAGE\",\"secret\":\"$APP-new-db\"}" | py prod patches > state/p || die "could not prepare the change. Nothing was changed"
sed -n 1p state/p > state/back.json; sed -n 2p state/p > state/up.json; sed -n 3p state/p > state/finish.json; rm state/p; echo "$R" > state/replicas
[ -s state/finish.json ] || die "could not prepare the change. Nothing was changed"
printf %s "$NEWDB" | py prod newurl | k create secret generic "$APP-new-db" --from-file=DATABASE_URL=/dev/stdin --dry-run=client -o yaml | k apply -f - >/dev/null || die "could not save the new address. Nothing was changed"
k scale deploy "$APP" --replicas=0 >/dev/null; k wait --for=delete pod -l "$SEL" --timeout=180s >/dev/null 2>&1; [ -z "$(k get pod -l "$SEL" --no-headers 2>/dev/null)" ] || die "a LiteLLM pod is still running. Is Argo CD or an HPA bringing it back? Run bash 5-back.sh"
ok "0 pods"
e=$(pgsh <<<"dropdb --if-exists $NEWDB 2>&1 | grep -i 'error'; createdb $NEWDB 2>/dev/null || PGPASSWORD=\"\${POSTGRES_PASSWORD:-}\" createdb -U \"\${POSTGRES_USER:-postgres}\" -O \"\$PGUSER\" $NEWDB 2>&1")
[ -z "$e" ] || { echo "$e"; die "could not create the new database. Run bash 5-back.sh"; }
copy_db prod
pgsh <<<"psql -Xq $NEWDB -c 'update _prisma_migrations set rolled_back_at=now() where finished_at is null and rolled_back_at is null'"
k patch deploy "$APP" --type=strategic --patch-file state/up.json >/dev/null || die "could not change the Deployment. Run bash 5-back.sh"
k scale deploy "$APP" --replicas=1 >/dev/null; say "Starting LiteLLM $NEW on the new database. It updates the tables first..."
wait_up k "$APP" 900 "$SEL" || die "it did not come up. Run bash 5-back.sh, and look for the log line in the guide"
say "Running the same checks again..."; checks prod > state/after.txt; say ""
if side state/before.txt "before, $OLD" state/after.txt "after, $NEW"; then say ""; ok "the upgrade worked. Log in to the UI in the browser too, and then: bash 6-finish.sh"
else say ""; look "something is different. To go back: bash 5-back.sh"; exit 1; fi
