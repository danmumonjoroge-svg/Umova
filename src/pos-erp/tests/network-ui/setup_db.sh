#!/bin/sh
sh /home/claude/uitest/start_pg.sh
export PGHOST=/var/tmp/pgnet PGPORT=5536 PGUSER=postgres
T=/home/claude/proj/pos-erp/schema
psql -q -d postgres -c "drop database if exists ${UI_DB:-p36ui}" -c "create database ${UI_DB:-p36ui}" >/dev/null 2>&1
for f in $T/tests/phase35_stubs.sql $T/tests/phase36_stubs.sql $T/tests/phase57_stubs.sql $T/phase35_offline_idempotency.sql $T/phase36_network.sql $T/phase55_network_catalogue.sql $T/phase56_network_pricing.sql $T/phase57_network_admin.sql $T/phase59_network_logistics.sql $T/phase60_network_checkout.sql $T/phase61_network_shipments.sql $T/phase62_network_receipt.sql $T/phase63_market_15_network_order_map.sql $T/phase63_market_16_location_setup.sql /home/claude/uitest/seed.sql; do
  psql -q -v ON_ERROR_STOP=1 -d ${UI_DB:-p36ui} -f $f >/dev/null 2>/tmp/ui_seed_err.txt || { echo "FAILED: $f"; cat /tmp/ui_seed_err.txt | head -5; exit 1; }
done
echo seeded
