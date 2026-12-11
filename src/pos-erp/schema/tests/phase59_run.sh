#!/bin/sh
# usage: phase59_run.sh   (scratch Postgres only; see README). Needs a local server on $PGHOST/$PGPORT.
# Runs: (1) the ORIGINAL phase36 suite, (2) phase55, (3) phase56 and (4) phase57 suites, each on a database upgraded with phase59,
# (5) the phase59 scenarios, (6) an upgrade check: offers that existed before phase59 keep working and nothing is priced for delivery until an administrator sets it up.
# phase59 reuses the phase35/36/55/57 stubs; it needs no stubs of its own.
export PGHOST=${PGHOST:-/var/tmp/pgnet} PGPORT=${PGPORT:-5536} PGUSER=postgres
cd "$(dirname "$0")"
build() {   # $1 = database, $2 = "p59" (apply phase59 twice) or "p57" (stop after phase57)
  psql -q -d postgres -c "drop database if exists $1" -c "create database $1" >/dev/null 2>&1
  for f in phase35_stubs.sql phase36_stubs.sql phase55_stubs.sql phase57_stubs.sql; do psql -q -v ON_ERROR_STOP=1 -d $1 -f $f >/dev/null || { echo "$f failed"; exit 1; }; done
  for m in phase35_offline_idempotency phase36_network phase55_network_catalogue phase56_network_pricing phase57_network_admin; do
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../$m.sql >/dev/null 2>/tmp/p59_base.txt || { echo "$m FAILED"; head -5 /tmp/p59_base.txt; exit 1; }
  done
  if [ "$2" = p59 ]; then
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase59_network_logistics.sql >/dev/null 2>/tmp/p59_mig.txt || { echo "PHASE59 MIGRATION FAILED"; cat /tmp/p59_mig.txt; exit 1; }
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase59_network_logistics.sql >/dev/null 2>/dev/null || { echo "PHASE59 NOT RE-RUNNABLE"; exit 1; }
  fi
}
show() { psql -d $1 -Atc "select (case when ok then 'PASS ' else 'FAIL ' end)||name from t_res $2 order by n"; psql -d $1 -Atc "select 'TOTAL '||count(*)||' FAIL '||count(*) filter (where not ok) from t_res"; }
for s in 36 55 56 57; do
  build p59reg$s p59
  psql -q -d p59reg$s -f phase${s}_scenarios.sql >/dev/null 2>/tmp/p59_reg${s}_err.txt
  echo "--- phase$s regression on a phase59 database ---"; show p59reg$s "where not ok"
done
build p59new p59
psql -q -d p59new -f phase59_scenarios.sql >/dev/null 2>/tmp/p59_err.txt
echo "--- phase59 scenarios ---"; show p59new "${SHOWALL:+}"
grep -i "error" /tmp/p59_err.txt | head -8
# upgrade: an offer published under phase57 keeps working after phase59; delivery is "not set up" until an administrator does it
build p59up p57
psql -q -v ON_ERROR_STOP=1 -d p59up <<'SQL' >/dev/null 2>&1
INSERT INTO pos_tenants VALUES ('00000000-0000-0000-0000-0000000000a1','Old Seller','0','approved'),('00000000-0000-0000-0000-0000000000a2','Old Buyer','0','approved');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, name, is_active) VALUES ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000a1',true,'Old Item','active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',100);
INSERT INTO network_offers (tenant_id, product_id, price_mode, network_price, min_order_qty, show_stock) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000c1','SHOW',50,2,true);
SQL
psql -q -v ON_ERROR_STOP=1 -d p59up -f ../phase59_network_logistics.sql >/dev/null 2>/tmp/p59_up.txt || { echo "UPGRADE MIGRATION FAILED"; cat /tmp/p59_up.txt; }
echo "--- upgrade of existing offers ---"
psql -d p59up -Atc "set test.tenant='00000000-0000-0000-0000-0000000000a2'" -c "set test.perms='purchases.create,inventory.view'" \
  -c "select 'old offer still searchable: price '||(e->>'price') from jsonb_array_elements(network_search_offers('old')) e" 2>&1 | grep -v '^SET'
psql -d p59up -Atc "select 'new columns empty: '||(count(*) filter (where unit_weight_kg is null and unit_volume_m3 is null) = count(*)) from network_offers"
psql -d p59up -Atc "select 'no vehicles, rates or policies invented: '||((select count(*) from network_vehicle_categories)+(select count(*) from network_vehicle_rates)+(select count(*) from network_delivery_policies) = 0)"
psql -d p59up -Atc "select 'profiles have collection unset and no free-delivery amount: '||(count(*) filter (where collection_allowed is not null or free_delivery_threshold is not null) = 0) from network_business_profiles"
