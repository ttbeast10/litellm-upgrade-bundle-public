#!/usr/bin/env bash
# After the upgrade: the probes and the usual number of pods. Then it says what is left for you.
. "$(dirname "$0")/lib/common.sh"; facts; [ "$F_VERSION" = "$NEW" ] && [ "$F_DB" = "$NEWDB" ] || die "production does not run $NEW on the new database"
[ "$(cat state/finish.json)" = "[]" ] || k patch deploy "$APP" --type=json --patch-file state/finish.json >/dev/null || die "could not put the probes back"
k scale deploy "$APP" --replicas="$(cat state/replicas)" >/dev/null; k rollout status deploy "$APP" --timeout=900s | tail -1; ok "$(cat state/replicas) pod(s), with the usual probes"
cat <<X

Left for you:
1. In your chart or manifests, write the image $IMAGE
   and the database name '$NEWDB' at the end of DATABASE_URL. Without this, the next deploy goes back to the old one.
2. Turn Argo CD sync and the HPA back on, if you turned them off.
3. bash 2-staging.sh delete      staging holds real keys
4. When you no longer need the way back: rm -r state      it holds a copy of the Deployment
X
