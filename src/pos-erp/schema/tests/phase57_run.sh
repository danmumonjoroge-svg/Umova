#!/bin/sh
# usage: phase57_run.sh   (scratch Postgres only; see README). Needs a local server on $PGHOST/$PGPORT.
# Runs: (1) the ORIGINAL phase36 suite, (2) the phase55 suite and (3) the phase56 suite, each on a database upgraded with phase57,
# (4) the phase57 scenarios, (5) an upgrade check: businesses that existed before phase57 get a profile and nothing else changes.
# phase57 reuses phase35_stubs.sql + phase36_stubs.sql + phase55_stubs.sql and adds phase57_stubs.sql (auth.uid, is_pos_session, pos_staff, auth.users).
export PGHOST=${PGHOST:-/var/tmp/pgnet} PGPORT=${PGPORT:-5536} PGUSER=postgres
cd "$(dirname "$0")"
build() {   # $1 = database, $2 = "p57" (apply phase57 twice) or "p56" (stop after phase56)
  psql -q -d postgres -c "drop database if exists $1" -c "create database $1" >/dev/null 2>&1
  for f in phase35_stubs.sql phase36_stubs.sql phase55_stubs.sql phase57_stubs.sql; do psql -q -v ON_ERROR_STOP=1 -d $1 -f $f >/dev/null || { echo "$f failed"; exit 1; }; done
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase35_offline_idempotency.sql >/dev/null 2>&1 || { echo "PHASE35 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase36_network.sql >/dev/null 2>&1 || { echo "PHASE36 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase55_network_catalogue.sql >/dev/null 2>&1 || { echo "PHASE55 FAILED"; exit 1; }
  psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase56_network_pricing.sql >/dev/null 2>&1 || { echo "PHASE56 FAILED"; exit 1; }
  if [ "$2" = p57 ]; then
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase57_network_admin.sql >/dev/null 2>/tmp/p57_mig.txt || { echo "PHASE57 MIGRATION FAILED"; cat /tmp/p57_mig.txt; exit 1; }
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase57_network_admin.sql >/dev/null 2>/dev/null || { echo "PHASE57 NOT RE-RUNNABLE"; exit 1; }
  fi
}
show() { psql -d $1 -Atc "select (case when ok then 'PASS ' else 'FAIL ' end)||name from t_res $2 order by n"; psql -d $1 -Atc "select 'TOTAL '||count(*)||' FAIL '||count(*) filter (where not ok) from t_res"; }
for s in 36 55 56; do
  build p57reg$s p57
  psql -q -d p57reg$s -f phase${s}_scenarios.sql >/dev/null 2>/tmp/p57_reg${s}_err.txt
  echo "--- phase$s regression on a phase57 database ---"; show p57reg$s "where not ok"
done
build p57new p57
psql -q -d p57new -f phase57_scenarios.sql >/dev/null 2>/tmp/p57_err.txt
echo "--- phase57 scenarios ---"; show p57new
grep -i "error" /tmp/p57_err.txt | head -5
# upgrade: businesses and offers that existed under phase56 keep working after phase57, and every business gets a profile (nothing public)
build p57up p56
psql -q -v ON_ERROR_STOP=1 -d p57up <<'SQL' >/dev/null 2>&1
INSERT INTO pos_tenants VALUES ('00000000-0000-0000-0000-0000000000a1','Old Seller','0','approved'),('00000000-0000-0000-0000-0000000000a2','Old Buyer','0','approved');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, name, is_active) VALUES ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000a1',true,'Old Item','active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',100);
INSERT INTO network_offers (tenant_id, product_id, price_mode, network_price, min_order_qty, show_stock) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000c1','SHOW',50,2,true);
SQL
psql -q -v ON_ERROR_STOP=1 -d p57up -f ../phase57_network_admin.sql >/dev/null 2>/tmp/p57_up.txt || { echo "UPGRADE MIGRATION FAILED"; cat /tmp/p57_up.txt; }
echo "--- upgrade of existing businesses ---"
psql -d p57up -Atc "select 'profiles created: '||count(*)||' (expect 2), none public, none verified: '||(count(*) filter (where public_listing or verification_status <> 'NOT_VERIFIED') = 0) from network_business_profiles"
psql -d p57up -Atc "select 'names copied: '||(string_agg(display_name, ',' order by display_name) = 'Old Buyer,Old Seller') from network_business_profiles"
psql -d p57up -Atc "set test.tenant='00000000-0000-0000-0000-0000000000a2'" -c "set test.perms='purchases.create,inventory.view'" \
  -c "select 'old offer still searchable: price '||(e->>'price') from jsonb_array_elements(network_search_offers('old')) e" 2>&1 | grep -v '^SET'
psql -d p57up -Atc "select 'admins at start: '||count(*)||' (expect 0)' from network_admins"
