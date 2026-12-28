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
# Parcours A : projet neuf (migration 0001)
$RUN "$BIN/createdb -h $D -p 55432 nexapay_neuf"
for f in tests/db/00_stub_supabase.sql supabase/migrations/0001_fondations.sql supabase/seed.sql tests/db/10_tests.sql; do
  echo "[neuf] $f"; O=""; case "$f" in supabase/migrations/*) O="-1";; esac; psql_ $O -d nexapay_neuf -f "$ROOT/$f" | grep -E "TESTS" || true
done
# Parcours B : projet existant (schéma actuel + migration d'évolution 0002)
$RUN "$BIN/createdb -h $D -p 55432 nexapay_existant"
for f in tests/db/00_stub_supabase.sql tests/db/05_schema_existant.sql supabase/migrations/0002_evolution_existant.sql supabase/seed.sql tests/db/20_tests_evolution.sql tests/db/10_tests.sql supabase/migrations/0003_moteur_simulation.sql tests/db/30_tests_moteur.sql supabase/migrations/0004_transferer_frais_configures.sql tests/db/40_tests_transferer.sql supabase/migrations/0005_portefeuille_commercant.sql tests/db/50_tests_portefeuille_commercant.sql supabase/migrations/0006_notifications_programmes.sql tests/db/60_tests_notifications_programmes.sql supabase/migrations/0007_envoi_par_identifiant.sql tests/db/70_tests_envoi_identifiant.sql supabase/migrations/0008_cagnottes_sous_comptes.sql tests/db/80_tests_cagnottes_sous_comptes.sql; do
  echo "[existant] $f"; O=""; case "$f" in supabase/migrations/*) O="-1";; esac; psql_ $O -d nexapay_existant -f "$ROOT/$f" | grep -E "TESTS" || true
done
