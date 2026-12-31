#!/usr/bin/env bash
# Reads the running LiteLLM and its database, and says what to know before the upgrade. Changes nothing.
. "$(dirname "$0")/lib/common.sh"; facts; PGE=$(pgenv)
say "LiteLLM     $NS/$APP, version $F_VERSION, $(k get deploy "$APP" -o jsonpath='{.spec.replicas}') pod(s)"
say "Image       $IMG"; say "New image   $IMAGE"; say "Database    $F_DB, user $F_DBUSER, in pod $PG"; say ""
[ "$F_VERSION" = "$OLD" ] && ok "version $OLD" || look "the version is $F_VERSION. These scripts were tested from $OLD"
if [ "$F_MKWEAK" = 1 ]; then look "the master key is sk-1234 or missing. The scripts let 1.108.35 start with it. Replace it after the upgrade (see the guide)"
else ok "master key, $F_MKLEN characters. The new LiteLLM gets the same one"; fi
[ "$F_SALT" = 1 ] && ok "there is a salt key. The new LiteLLM gets the same one" || ok "no salt key. Don't add one now"
[ "$F_DBLIT" = 1 ] && look "the database address is written inside config.yaml. Move it to the DATABASE_URL variable first, or 4-upgrade.sh stops"
[ "$F_DB" = "$NEWDB" ] && look "the database is already called '$NEWDB'. 4-upgrade.sh would stop"
[ -n "$F_REDIS" ] && look "Redis is in use ($F_REDIS). Staging runs without it. Production keeps it"
[ -n "$F_FALLBACK" ] && look "in config.yaml, $F_FALLBACK is written as text. 1.108.35 wants a list: [{\"model-a\": [\"model-b\"]}]"
p=$(k get deploy "$APP" -o jsonpath="{range .spec.template.spec.containers[?(@.name==\"$C\")]}{.livenessProbe}{.startupProbe}{end}"); [ -n "$p" ] && ok "there is a liveness or startup probe. 4-upgrade.sh takes it out, and 6-finish.sh puts it back"
[ -n "$(k get hpa --no-headers 2>/dev/null | grep "Deployment/$APP ")" ] && look "there is an HPA. Delete it or pause it until 6-finish.sh"
k get deploy "$APP" -o yaml | grep -q 'argocd.argoproj.io' && look "Argo CD manages this Deployment. Turn off auto-sync until you finish"
r=$(pgsh <<'X'
psql -XAt "$DB" 2>&1 <<'Q'
select 'SIZE|'||pg_size_pretty(pg_database_size(current_database()))||'|'||pg_size_pretty(coalesce(sum(pg_total_relation_size(c.oid)) filter (where relname not like '%pendLog%'),0)) from pg_class c join pg_namespace n on n.oid=relnamespace where relkind='r' and nspname=current_schema();
select 'PGV|'||current_setting('server_version');
select 'ROWS|'||(select count(*) from "LiteLLM_VerificationToken")||'|'||(select count(*) from "LiteLLM_ProxyModelTable");
select 'STUCK|'||migration_name from _prisma_migrations where finished_at is null and rolled_back_at is null;
select 'HEALED|'||migration_name from _prisma_migrations where finished_at is null and rolled_back_at is not null;
Q
echo "DISK|$(df -Ph "${PGDATA:-/var/lib/postgresql}" 2>/dev/null | awk 'END{print $4}')"
X
)
echo "$r" | grep -q '^SIZE' || die "could not read the database from pod $PG: $(echo "$r" | head -2)"
f(){ echo "$r" | sed -n "s/^$1|//p"; }
ok "Postgres $(f PGV). The whole database: $(f SIZE | cut -d'|' -f1). What will be copied, without the logs: $(f SIZE | cut -d'|' -f2). Free disk: $(f DISK)"
ok "$(f ROWS | cut -d'|' -f1) keys and $(f ROWS | cut -d'|' -f2) models are stored in the database. UI logins count as keys too"
[ -n "$(f STUCK)" ] && look "a migration never finished: $(f STUCK). The scripts mark it as rolled back in the copy, not in the original"
[ -n "$(f HEALED)" ] && ok "an earlier upgrade stopped in the middle ($(f HEALED | head -1)) and LiteLLM cleaned it up later"
say ""; say "A LOOK line has something to do or to know. The guide says what. Next: bash 2-staging.sh"
