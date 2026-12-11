#!/bin/sh
# usage: phase62_run.sh   (scratch Postgres only; see README). Needs a local server on $PGHOST/$PGPORT.
# Runs: (1) the ORIGINAL phase36 suite, (2) phase55, (3) phase56 and (4) phase57 suites, each on a database upgraded with phase60, plus the phase59 suite,
# (5) the phase62 scenarios, (6) an upgrade check: an order dispatched before phase62 can be received after it when its request is retried after the upgrade.
# phase60 reuses the phase35/36/55/57 stubs; it needs no stubs of its own.
export PGHOST=${PGHOST:-/var/tmp/pgnet} PGPORT=${PGPORT:-5536} PGUSER=postgres
cd "$(dirname "$0")"
build() {   # $1 = database, $2 = "p62" (apply phase62 twice) or "p61" (stop after phase61)
  psql -q -d postgres -c "drop database if exists $1" -c "create database $1" >/dev/null 2>&1
  for f in phase35_stubs.sql phase36_stubs.sql phase55_stubs.sql phase57_stubs.sql; do psql -q -v ON_ERROR_STOP=1 -d $1 -f $f >/dev/null || { echo "$f failed"; exit 1; }; done
  for m in phase35_offline_idempotency phase36_network phase55_network_catalogue phase56_network_pricing phase57_network_admin phase59_network_logistics phase60_network_checkout phase61_network_shipments; do
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../$m.sql >/dev/null 2>/tmp/p62_base.txt || { echo "$m FAILED"; head -5 /tmp/p62_base.txt; exit 1; }
  done
  if [ "$2" = p62 ]; then
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase62_network_receipt.sql >/dev/null 2>/tmp/p62_mig.txt || { echo "PHASE62 MIGRATION FAILED"; cat /tmp/p62_mig.txt; exit 1; }
    psql -q -v ON_ERROR_STOP=1 -d $1 -f ../phase62_network_receipt.sql >/dev/null 2>/dev/null || { echo "PHASE62 NOT RE-RUNNABLE"; exit 1; }
  fi
}
show() { psql -d $1 -Atc "select (case when ok then 'PASS ' else 'FAIL ' end)||name from t_res $2 order by n"; psql -d $1 -Atc "select 'TOTAL '||count(*)||' FAIL '||count(*) filter (where not ok) from t_res"; }
for s in 36 55 56 57 59 60 61; do
  build p62reg$s p62
  psql -q -d p62reg$s -f phase${s}_scenarios.sql >/dev/null 2>/tmp/p62_reg${s}_err.txt
  echo "--- phase$s regression on a phase62 database ---"; show p62reg$s "where not ok"
done
build p62new p62
psql -q -d p62new -f phase62_scenarios.sql >/dev/null 2>/tmp/p62_err.txt
echo "--- phase62 scenarios ---"; show p62new "${SHOWALL:+}"
grep -i "error" /tmp/p62_err.txt | head -8
# upgrade: a dispatched order placed before phase62 keeps working; nothing is invented; the old dispatch retry still returns the same answer
build p62up p61
psql -q -v ON_ERROR_STOP=1 -d p62up <<'SQL' >/dev/null 2>&1
INSERT INTO pos_tenants VALUES ('00000000-0000-0000-0000-0000000000a1','Old Seller','0','approved'),('00000000-0000-0000-0000-0000000000a2','Old Buyer','0','approved');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000a1',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, name, is_active) VALUES ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000a1',true,'Old Item','active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES ('00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',100);
INSERT INTO network_offers (id, tenant_id, product_id, price_mode, network_price, min_order_qty, show_stock, delivery_fee) VALUES ('00000000-0000-0000-0000-0000000000f1','00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000c1','SHOW',50,2,true,30);
SQL
BUYER="set test.tenant='00000000-0000-0000-0000-0000000000a2'"; SELLER="set test.tenant='00000000-0000-0000-0000-0000000000a1'"; PERMS="set test.perms='purchases.create,inventory.view,sales.create,sales.view'"
OID=$(psql -d p62up -Atq -c "$BUYER" -c "$PERMS" -c "select network_submit_order('UPGRADE-0001','[{\"offer_id\":\"00000000-0000-0000-0000-0000000000f1\",\"quantity\":4}]','DELIVERY','Old street',null,null) ->> 'order_id'" | tail -1)
psql -d p62up -Atq -c "$SELLER" -c "$PERMS" -c "select network_confirm_order('$OID','UPGRADE-CNF-01') ->> 'status'" -c "select network_dispatch_order('$OID','UPGRADE-DSP-01') ->> 'status'" >/dev/null
psql -q -v ON_ERROR_STOP=1 -d p62up -f ../phase62_network_receipt.sql >/dev/null 2>/tmp/p62_up.txt || { echo "UPGRADE MIGRATION FAILED"; cat /tmp/p62_up.txt; }
echo "--- upgrade ---"
psql -d p62up -Atq -c "$SELLER" -c "$PERMS" -c "select 'old dispatch retry still answers: '||(network_dispatch_order('$OID','UPGRADE-DSP-01') ->> 'status')" | tail -1
psql -d p62up -Atq -c "$BUYER" -c "$PERMS" -c "select 'an order dispatched before the upgrade can be received after it: '||(network_receive_order('$OID','UPGRADE-RCV-01') ->> 'status')" | tail -1
psql -d p62up -Atq -c "$BUYER" -c "$PERMS" -c "select 'retrying the receipt answers the same, received once: '||(network_receive_order('$OID','UPGRADE-RCV-01') ->> 'status')||' '||(select sum(qty_received) from network_order_lines)" | tail -1
psql -d p62up -Atc "select 'orders: '||count(*)||' (expect 1), status: '||min(status) from network_orders"
psql -d p62up -Atc "select 'dispute messages: '||count(*)||' (expect 0, nothing invented)' from network_dispute_messages"
