#!/bin/sh
# usage: phase56_run.sh   (scratch Postgres only; see README). Needs a local server on $PGHOST/$PGPORT.
# Runs: (1) the ORIGINAL phase36 suite and (2) the phase55 suite on a database upgraded with phase56, (3) the phase56 scenarios,
# (4) an upgrade check: offers that existed before phase56 keep working and get a starting history row.
# phase56 needs no stubs of its own: it reuses phase35_stubs.sql + phase36_stubs.sql + phase55_stubs.sql.
export PGHOST=${PGHOST:-/var/tmp/pgnet} PGPORT=${PGPORT:-5536} PGUSER=postgres
cd "$(dirname "$0")"
build() {   # $1 = database, $2 = "p56" (apply phase56 twice) or "p55" (stop after phase55)
  psql -q -d postgres -c "drop database if exists $1" -c "create database $1" >/dev/null 2>&1
  for f in phase35_stubs.sql phase36_stubs.sql phase55_stubs.sql; do psql -q -v ON_ERROR_STOP=1 -d $1 -f $f >/dev/null || { echo "$f failed"; exit 1; }; done
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase35_offline_idempotency.sql >/dev/null 2>&1 || { echo "PHASE35 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase36_network.sql >/dev/null 2>&1 || { echo "PHASE36 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase55_network_catalogue.sql >/dev/null 2>&1 || { echo "PHASE55 FAILED"; exit 1; }
  if [ "$2" = p56 ]; then
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase56_network_pricing.sql >/dev/null 2>/tmp/p56_mig.txt || { echo "PHASE56 MIGRATION FAILED"; cat /tmp/p56_mig.txt; exit 1; }
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase56_network_pricing.sql >/dev/null 2>/dev/null || { echo "PHASE56 NOT RE-RUNNABLE"; exit 1; }
  fi
}
show() { psql -d $1 -Atc "select (case when ok then 'PASS ' else 'FAIL ' end)||name from t_res $2 order by n"; psql -d $1 -Atc "select 'TOTAL '||count(*)||' FAIL '||count(*) filter (where not ok) from t_res"; }
# 1. the original phase36 suite on a phase56 database
build p56reg36 p56
psql -q -d p56reg36 -f phase36_scenarios.sql >/dev/null 2>/tmp/p56_reg36_err.txt
echo "--- phase36 regression on a phase56 database ---"; show p56reg36 "where not ok"
# 2. the phase55 suite on a phase56 database
build p56reg55 p56
psql -q -d p56reg55 -f phase55_scenarios.sql >/dev/null 2>/tmp/p56_reg55_err.txt
echo "--- phase55 regression on a phase56 database ---"; show p56reg55 "where not ok"
# 3. the new scenarios
build p56new p56
psql -q -d p56new -f phase56_scenarios.sql >/dev/null 2>/tmp/p56_err.txt
echo "--- phase56 scenarios ---"; show p56new
grep -i "error" /tmp/p56_err.txt | head -5
# 4. upgrade: offers created under phase55 (no price breaks) must still work after phase56, and get one starting history row
build p56up p55
psql -q -v ON_ERROR_STOP=1 -d p56up <<'SQL' >/dev/null 2>&1
INSERT INTO pos_tenants VALUES ('00000000-0000-0000-0000-0000000000a1','Old Seller','0','approved'),('00000000-0000-0000-0000-0000000000a2','Old Buyer','0','approved');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, name, is_active) VALUES ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000a1',true,'Old Item','active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',100);
INSERT INTO network_offers (tenant_id, product_id, price_mode, network_price, min_order_qty, show_stock) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000c1','SHOW',50,2,true);
INSERT INTO network_offers (tenant_id, product_id, price_mode, min_order_qty) SELECT '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'REQUEST', 1 WHERE false;
SQL
psql -q -v ON_ERROR_STOP=1 -d p56up -f ../phase56_network_pricing.sql >/dev/null 2>/tmp/p56_up.txt || { echo "UPGRADE MIGRATION FAILED"; cat /tmp/p56_up.txt; }
echo "--- upgrade of existing offers ---"
psql -d p56up -Atc "set test.tenant='00000000-0000-0000-0000-0000000000a2'" -c "set test.perms='purchases.create,inventory.view'" \
  -c "select 'old offer searched: price '||(e->>'price')||' est '||(e->>'est_total_at_min')||' breaks '||jsonb_array_length(e->'price_breaks') from jsonb_array_elements(network_search_offers('old')) e" 2>&1 | grep -v '^SET'
psql -d p56up -Atc "select 'starting history rows: '||count(*)||' (expect 1, kind BASE, price 50)' from network_offer_price_history where kind='BASE' and unit_price=50"
psql -d p56up -Atc "select 'new columns default ok: '||(order_multiple is null and valid_until is null and units_per_sell_unit=1) from network_offers"
