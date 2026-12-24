#!/bin/sh
# Teste les migrations et les droits par rôle sur une base PostgreSQL locale VIDE (15 ou plus).
# Usage : DATABASE_URL=postgres://... supabase/tests/lancer.sh
set -eu
cd "$(dirname "$0")/.."
sql() { psql "$DATABASE_URL" -q -v ON_ERROR_STOP=1 "$@"; }
sql -f tests/supabase_local.sql
for f in migrations/*.sql donnees_demo.sql; do sql -1 -o /dev/null -f "$f"; done
sql -c "insert into auth.users (email, email_confirmed_at) select email_connexion, now() from salaries where email_connexion is not null"
sql -f tests/00_outils.sql
sql -o /dev/null -f tests/01_mvp.sql
sql -o /dev/null -f tests/02_phases_2_a_5.sql
echo "Tous les tests passent."
