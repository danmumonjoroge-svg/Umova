#!/bin/sh
# usage: phase55_run.sh   (scratch Postgres only; see README). Needs a local server on $PGHOST/$PGPORT.
export PGHOST=${PGHOST:-/var/tmp/pgnet} PGPORT=${PGPORT:-5536} PGUSER=postgres
cd "$(dirname "$0")"
build() {   # $1 = database, $2 = "with" or "without" lb_product_barcodes
  psql -q -d postgres -c "drop database if exists $1" -c "create database $1" >/dev/null 2>&1
  psql -q -v ON_ERROR_STOP=1 -d $1 -f phase35_stubs.sql >/dev/null || { echo "stubs failed"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f phase36_stubs.sql >/dev/null || { echo "phase36 stubs failed"; exit 1; }
  [ "$2" = with ] && { psql -q -v ON_ERROR_STOP=1 -d $1 -f phase55_stubs.sql >/dev/null || { echo "phase55 stubs failed"; exit 1; }; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase35_offline_idempotency.sql >/dev/null 2>&1 || { echo "PHASE35 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase36_network.sql >/dev/null 2>&1 || { echo "PHASE36 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase55_network_catalogue.sql >/dev/null 2>/tmp/p55_mig.txt || { echo "PHASE55 MIGRATION FAILED"; cat /tmp/p55_mig.txt; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase55_network_catalogue.sql >/dev/null 2>/dev/null || { echo "PHASE55 NOT RE-RUNNABLE"; exit 1; }
}
# 1. regression: the ORIGINAL phase36 scenario suite must still pass on a database upgraded with phase55
build p55reg with
psql -q -d p55reg -f phase36_scenarios.sql >/dev/null 2>/tmp/p55_reg_err.txt
echo "--- phase36 regression on a phase55 database ---"
psql -d p55reg -Atc "select (case when ok then 'PASS ' else 'FAIL ' end)||name from t_res where not ok order by n"
psql -d p55reg -Atc "select 'TOTAL '||count(*)||' FAIL '||count(*) filter (where not ok) from t_res"
# 2. the new scenarios
build p55new with
psql -q -d p55new -f phase55_scenarios.sql >/dev/null 2>/tmp/p55_err.txt
echo "--- phase55 scenarios ---"
psql -d p55new -Atc "select (case when ok then 'PASS ' else 'FAIL ' end)||name from t_res order by n"
psql -d p55new -Atc "select 'TOTAL '||count(*)||' FAIL '||count(*) filter (where not ok) from t_res"
grep -i "error" /tmp/p55_err.txt | head -5
# 3. database WITHOUT lb_product_barcodes: search must still work
build p55nopb without
psql -q -d p55nopb -f phase55_scenarios.sql >/dev/null 2>&1
echo "--- no lb_product_barcodes table: search and helpers still run ---"
psql -d p55nopb -Atc "set test.tenant='00000000-0000-0000-0000-0000000000a2'" -c "set test.perms='purchases.create,inventory.view'" -c "select 'search ok '||jsonb_array_length(network_search_offers('fresh'))" 2>&1 | tail -1
