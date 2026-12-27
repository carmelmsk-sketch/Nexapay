#!/usr/bin/env bash
# Lance un PostgreSQL jetable (en tant qu'utilisateur « postgres »), applique migration + seed + tests, puis l'arrête.
# Usage : scripts/test-db-local.sh   (PostgreSQL 14+ requis ; aucun service distant n'est contacté)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
BIN=$(ls -d /usr/lib/postgresql/*/bin | sort -V | tail -1)
D=$(mktemp -d); chmod 755 "$D"
if [ "$(id -u)" = 0 ]; then
  chown postgres "$D"; RUN="su postgres -c"
else RUN="bash -c"; fi
$RUN "$BIN/initdb -D $D/data -A trust -U postgres >/dev/null"
$RUN "$BIN/pg_ctl -D $D/data -o '-p 55432 -k $D -c listen_addresses=' -l $D/log -w start >/dev/null"
trap '$RUN "$BIN/pg_ctl -D $D/data -m immediate stop >/dev/null" || true; rm -rf "$D"' EXIT
export PGHOST=$D PGPORT=55432 PGUSER=postgres
psql_() { psql -v ON_ERROR_STOP=1 -q -X "$@"; }
$RUN "$BIN/createdb -h $D -p 55432 nexapay_test"
for f in tests/db/00_stub_supabase.sql supabase/migrations/*.sql supabase/seed.sql tests/db/10_tests.sql; do
  echo "→ $f"; psql_ -d nexapay_test -f "$ROOT/$f"
done
