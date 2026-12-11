# Umova Market: database link

Apply in this order, on a STAGING copy of your Supabase project first (each file can be re-run safely):

1. `0001_market_schema.sql`   tables, locks, helper functions (checks that the POS ERP tables it relies on exist)
2. `0002_market_discovery.sql` public search, shop pages, basket check (callable by visitors)
3. `0003_market_seller_checkout.sql` shop setup, publishing, checkout, order lifecycle
4. `0004_market_reviews_insights.sql` reviews, price reports, seller dashboard, shopper insights
5. `0005_market_seed_reference.sql` categories and Kenyan places (reference data only; no shops, no products)
6. `0006_market_transport.sql` vetted independent transporters: apply, staff approval, nearby list, rating, delivery-problem reports

Transporter rules: staff approve every transporter with `market_transporter_review` (service role only: use the SQL editor or a staff tool). Shoppers see name, vehicle, vehicle number, rating and straight-line distance from the shop (rounded to 0.5 km); the phone is given only for the transporter they chose. The platform never sets or guesses a transport charge. After hand-over the transporter is responsible for the goods; loss/damage/late reports are stored against the transporter for staff follow-up.

Design rules enforced in SQL: My Business (`lb_products`, `lb_inventory`) stays the source of truth; every table is locked and reached only through
allow-listed functions; shoppers are identified by `auth.uid()`, shops by the existing `get_current_tenant_id()` and `pos_require(...)`;
shops publish products on purpose (nothing appears automatically); exact stock, SKU, cost, tenant ids and shop coordinates are never returned;
a confirmed order keeps its price and cannot be edited.

Tests: `tests/run.sh` builds a scratch database with stand-ins for the ERP tables, applies the files twice, and runs `tests/scenarios.sql` (164 checks).
Needs a local Postgres 16 and `PGHOST/PGPORT/PGUSER`.
