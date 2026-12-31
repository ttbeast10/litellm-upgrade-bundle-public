# Shared by the numbered scripts.
set -uo pipefail; export LC_ALL=C MSYS_NO_PATHCONV=1; umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."; . ./settings.sh; PG_NS=${PG_NS:-$NS}; mkdir -p state
OLD=1.91.3; NEW=1.108.35; NEWDB=${NEWDB:-new}; NOLOGS="--exclude-table-data='*pend?og*'"
say(){ echo "$*"; }; ok(){ echo "OK    $*"; }; look(){ echo "LOOK  $*"; }; die(){ echo "STOP  $*"; exit 1; }
k(){ kubectl -n "$NS" "$@"; }; s(){ kubectl -n "$STAGING_NS" "$@"; }
command -v kubectl >/dev/null || die "kubectl is not installed here"
k get deploy "$APP" >/dev/null || die "no Deployment '$APP' in namespace '$NS'. Fix settings.sh"
kubectl -n "$PG_NS" get pod "$PG" >/dev/null || die "no pod '$PG' in namespace '$PG_NS'. Fix settings.sh"
C=$(k get deploy "$APP" -o jsonpath='{range .spec.template.spec.containers[*]}{.name}{" "}{.image}{"\n"}{end}' | awk 'NR==1{f=$1} {i=tolower($2); sub(/.*\//,"",i)} (i" "$1)~/litellm/{print $1; d=1; exit} END{if(!d)print f}')
IMG=$(k get deploy "$APP" -o jsonpath="{.spec.template.spec.containers[?(@.name==\"$C\")].image}")
IMAGE=${IMAGE:-$(echo "$IMG" | sed 's/@sha256.*//; s#:[^:/]*$##'):v$NEW}
SEL=$(k get deploy "$APP" -o go-template='{{range $a,$b := .spec.selector.matchLabels}}{{$a}}={{$b}},{{end}}'); SEL=${SEL%,}
# py <prod|staging> <mode> : runs lib/pod.py inside the LiteLLM pod. Data for it comes on stdin.
py(){
  local w=$1 m=$2 d; d=$(base64 | tr -d '\n')
  { echo "MODE='$m'"; echo "DATA='$d'"; cat lib/pod.py; } | if [ "$w" = prod ]; then k exec -i "deploy/$APP" -c "$C" -- python3 -; else s exec -i deploy/litellm -c litellm -- python3 -; fi
}
facts(){ local f; f=$(py prod facts </dev/null) || die "could not read the settings of the running LiteLLM pod"; eval "$f"; }
pgenv(){ py prod pgenv </dev/null; }                       # PGUSER, PGPASSWORD and DB as shell lines, for the Postgres pod only
pgsh(){ { echo "$PGE"; cat; } | kubectl -n "$PG_NS" exec -i "$PG" -- sh; }          # runs stdin as a script in production's Postgres pod
spg(){ { echo "$PGE"; cat; } | s exec -i deploy/postgres -- sh; }                   # the same in staging's
COUNTS='select format($$select %L, count(*) from %I$$, tablename, tablename) from pg_tables where schemaname=current_schema() and tablename not like $$%pendLog%$$ order by 1 \gexec'
wait_up(){ # <k|s> <deployment> <seconds>
  local t=0 c=0 r; while [ $t -lt "$3" ]; do
    r=$($1 get deploy "$2" -o jsonpath='{.status.readyReplicas}'); [ "${r:-0}" -ge 1 ] && { ok "LiteLLM is up after $t seconds"; return 0; }
    case "$($1 get pod -l "$4" --no-headers 2>/dev/null)" in
      *ImagePull*) look "the cluster can't pull the image. Is it in your registry under this exact name? $IMAGE"; return 1;;
      *CrashLoop*|*Error*) c=$((c+1)); [ $c -ge 12 ] && break;; esac
    [ $((t%30)) = 0 ] && say "      waiting: $($1 get pod -l "$4" --no-headers 2>/dev/null | awk '{print $2,$3,"restarts "$4}' | head -1)"
    sleep 5; t=$((t+5)); done
  look "LiteLLM did not come up. The last lines of its log:"; { $1 logs "deploy/$2" --previous --tail=15 2>/dev/null || $1 logs "deploy/$2" --tail=15; }; return 1
}
ask_login(){ # the same answers are used for every run of the checks in this script
  [ -n "${TEST_KEY+x}" ] && return
  say ""; say "For the checks. Nothing you type here is saved. Press Enter to skip a line."
  read -r -s -p "  An existing API key of a user (sk-...): " TEST_KEY; echo
  read -r -p "  A model that this key may call: " TEST_MODEL
  read -r -p "  Email of a regular user: " TEST_USER
  read -r -s -p "  Their password: " TEST_PASS; echo
}
checks(){ printf '%s\n%s\n%s\n%s\n' "${TEST_KEY:-}" "${TEST_MODEL:-}" "${TEST_USER:-}" "${TEST_PASS:-}" | py "$1" checks; }
side(){ # <file 1> <title 1> <file 2> <title 2> : the two results next to each other
  awk -F'\t' -v a="$2" -v b="$4" 'NR==FNR{x[$1]=$2; n[++c]=$1; next}{y[$1]=$2; if(!($1 in x)) n[++c]=$1}
    END{printf "%-46s %-18s %-18s\n","check",a,b; for(i=1;i<=c;i++){p=x[n[i]]; q=y[n[i]]; g=(p==q)?"same":"DIFFERENT"; if(p!=q)bad++; printf "%-46s %-18s %-18s %s\n",substr(n[i],1,46),p,q,g}
    print ""; if(bad){print "RESULT: " bad " different"; exit 1} print "RESULT: all " c " the same"}' "$1" "$3"
}
