#!/usr/bin/env bash
# Builds staging: its own namespace, its own Postgres, a copy of production without the logs, and LiteLLM 1.108.35.
# bash 2-staging.sh          build it, or build it again from the start
# bash 2-staging.sh delete   delete it, with the real keys that are in it
. "$(dirname "$0")/lib/common.sh"; . lib/copy.sh
[ "$STAGING_NS" != "$NS" ] && [ "$STAGING_NS" != "$PG_NS" ] || die "STAGING_NS must be a different namespace"
if kubectl get ns "$STAGING_NS" >/dev/null 2>&1; then
  [ "$(kubectl get ns "$STAGING_NS" -o jsonpath='{.metadata.labels.made-by}')" = litellm-upgrade-bundle ] || die "the namespace $STAGING_NS already exists and this script did not make it. Choose another name in settings.sh"
  say "Deleting the old staging..."; kubectl delete ns "$STAGING_NS" --timeout=180s >/dev/null || die "could not delete $STAGING_NS"
fi
[ "${1:-}" = delete ] && { rm -f state/staging-ok; ok "staging is deleted, with the keys that were in it"; exit 0; }
facts; PGE=$(pgenv); kubectl create ns "$STAGING_NS" >/dev/null && kubectl label ns "$STAGING_NS" made-by=litellm-upgrade-bundle >/dev/null || die "could not create the namespace $STAGING_NS"
say "Building staging in the namespace $STAGING_NS..."
D=$(k get deploy "$APP" -o json); R=$(echo "{\"deploy\":$D,\"container\":\"$C\"}" | py prod refs) || die "could not read the Deployment"
# shellcheck disable=SC2086
O=$([ -n "$R" ] && k get $R -o json --ignore-not-found); P=$(kubectl -n "$PG_NS" get pod "$PG" -o json); L=
for x in $(kubectl -n "$PG_NS" get pod "$PG" -o jsonpath='{.spec.imagePullSecrets[*].name}'); do L="$L${L:+,}$(kubectl -n "$PG_NS" get secret "$x" -o json)"; done
echo "{\"deploy\":$D,\"container\":\"$C\",\"objs\":${O:-{\}},\"pgpod\":$P,\"pull\":[$L],\"ns\":\"$STAGING_NS\",\"image\":\"$IMAGE\"}" | py prod staging | kubectl apply -f - >/dev/null || die "could not create staging"
s rollout status deploy/postgres --timeout=180s >/dev/null || { s get pod; die "the staging Postgres did not start"; }
for _ in $(seq 60); do s exec deploy/postgres -- sh -c 'pg_isready -q -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' >/dev/null 2>&1 && break; sleep 1; done; ok "staging has its own Postgres"
copy_db staging
s exec -i deploy/postgres -- sh -c "$STG_PSQL \"\$POSTGRES_DB\"" >/dev/null <<'Q' || die "could not clean the staging settings"
update "LiteLLM_Config" set param_value = param_value - array['cache','cache_params','callbacks','success_callback','failure_callback','service_callback','audit_log_callbacks','alerting','alerting_args','alert_types','alert_to_webhook_url','coordination_redis','redis_host','redis_port','redis_password','redis_url','database_url'] where jsonb_typeof(param_value)='object';
update "LiteLLM_Config" set param_value = param_value - array(select k from jsonb_object_keys(param_value) k where k like 'REDIS%' or k like 'SLACK%' or k like 'DATABASE%') where param_name='environment_variables' and jsonb_typeof(param_value)='object';
delete from "LiteLLM_CacheConfig";
update _prisma_migrations set rolled_back_at=now() where finished_at is null and rolled_back_at is null;
Q
s scale deploy/litellm --replicas=1 >/dev/null; say "Starting LiteLLM $NEW on the copy. It updates the tables first..."
wait_up s litellm 900 app=litellm-staging || die "staging did not come up. Production was not touched. Look for the log line in the guide"
[ "$F_REDIS" ] && say "      Staging runs without production's Redis, alerts and log sinks."
say ""; say "Next: bash 3-compare.sh"
