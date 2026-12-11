#!/bin/sh
# Builds a SCRATCH database, applies stubs and the five migrations (twice, to prove they can be re-run), then runs the scenarios.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres sh run.sh      (never point this at a real database)
set -e
D=${DB:-umarket_t}; HERE=$(cd "$(dirname "$0")" && pwd); S=$HERE/../sql
psql -q -d postgres -c "drop database if exists $D" -c "create database $D" >/dev/null
psql -q -v ON_ERROR_STOP=1 -d $D -f $HERE/stubs.sql >/dev/null
for pass in 1 2; do for f in 0001_market_schema 0002_market_discovery 0003_market_seller_checkout 0004_market_reviews_insights 0005_market_seed_reference 0006_market_transport; do
  psql -q -v ON_ERROR_STOP=1 -d $D -f $S/$f.sql >/dev/null 2>/tmp/umarket_err.txt || { echo "FAILED applying $f (pass $pass)"; cat /tmp/umarket_err.txt; exit 1; }
done; done
echo "migrations applied twice: OK"
psql -q -d $D -f $HERE/scenarios.sql 2>&1 | grep -E "^ *(FAIL|TOTAL)|ERROR" || true
