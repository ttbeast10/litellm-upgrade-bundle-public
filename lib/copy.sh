# copy_db <prod|staging> : copies the database without the log rows, then compares the number of rows table by table.
STG_PSQL='PGPASSWORD="$POSTGRES_PASSWORD" psql -Xq -U "$POSTGRES_USER"'
copy_db(){
  local e rc t0=$SECONDS; say "Copying the database without the log rows..."
  if [ "$1" = staging ]; then
    e=$( { pgsh <<<"pg_dump -Ox $NOLOGS \"\$DB\"" | s exec -i deploy/postgres -- sh -c "$STG_PSQL \"\$POSTGRES_DB\"" >/dev/null; } 2>&1 ); rc=$?
  else e=$(pgsh <<<"{ pg_dump -Ox $NOLOGS \"\$DB\" | psql -Xq $NEWDB >/dev/null; } 2>&1"); rc=$?; fi
  echo "$e" > state/copy.log;   e=$(echo "$e" | grep -E 'ERROR|FATAL|error:' | head -5); [ -z "$e" ] && [ $rc = 0 ] || { echo "$e"; die "the copy had errors. The old database was not touched"; }
  pgsh <<<"psql -XAt \"\$DB\" <<'Q'
$COUNTS
Q" > state/rows-old.txt
  if [ "$1" = staging ]; then s exec -i deploy/postgres -- sh -c "$STG_PSQL -At \"\$POSTGRES_DB\"" <<<"$COUNTS" > state/rows-new.txt
  else pgsh <<<"psql -XAt $NEWDB <<'Q'
$COUNTS
Q" > state/rows-new.txt; fi
  grep -q 'LiteLLM_VerificationToken|' state/rows-new.txt || die "the copy has no keys table. The old database was not touched"
  local d; d=$(diff state/rows-old.txt state/rows-new.txt | grep '^[<>]'); n(){ grep "LiteLLM_$1|" state/rows-new.txt | cut -d'|' -f2; }
  if [ -z "$d" ]; then ok "copied in $((SECONDS-t0)) seconds. Every table has the same number of rows: $(n VerificationToken) keys, $(n ProxyModelTable) models"
  elif [ "$1" = staging ]; then ok "copied in $((SECONDS-t0)) seconds: $(n VerificationToken) keys, $(n ProxyModelTable) models"; say "      Production kept working during the copy, so these tables changed since:"; echo "$d" | sed 's/^/        /'
  else echo "$d"; die "the copy does not match. The old database was not touched. Run bash 5-back.sh"; fi
}
