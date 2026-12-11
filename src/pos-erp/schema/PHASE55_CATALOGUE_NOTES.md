# Phase 55: Shared product catalogue and discovery (Network blueprint Phase 2)

Status: written and tested on a scratch Postgres 16 only. **Not applied to any real database.**
Blueprint: `NETWORK_EXPANSION_PHASE1_AUDIT.md`, Section 4, 7.3 to 7.5, 7.9.

## What changed
| Area | Change |
|---|---|
| Database | `schema/phase55_network_catalogue.sql`: 6 locked tables (categories, units, brands, products, product barcodes, review queue), 1 new nullable column `network_offers.network_product_id`, 13 functions. `network_publish_offer`, `network_my_offers` and `network_search_offers` are replaced by backwards-compatible versions. |
| Search | Server-side filters: brand, supplier, shared product, global category, in stock, can order now. Cost per kg / litre / piece and a "lowest price per unit" sort. Barcode search also matches shared GTINs and the seller's carton barcodes. |
| App | `CatalogueMatch.jsx` (new) inside `PublishSheet.jsx`; `FindStockPage.jsx` uses the server filters; `networkService.js` and `networkHelpers.js` gain the matching calls and label helpers. |
| Tests | `schema/tests/phase55_{stubs,scenarios}.sql` + `phase55_run.sh` (103 checks, plus the 97 phase36 checks re-run on an upgraded database); 4 new JS tests (12 pass). |

## Rules built in
* Shared product holds identity only. No SKU, cost, price, stock, supplier or customer data.
* A seller cannot edit shared identity. They propose a product or request a correction; both go to a staff queue.
* Same identity (brand + name + variant + size + pack type + units per pack) can exist only once. Enforced by the database, not only by the function.
* One active barcode belongs to one product. Only valid GTINs (8/12/13/14 digits, correct check digit) are shared; internal labels never link across sellers.
* One seller can have one live offer per shared product.
* Nothing links automatically: a barcode match is shown to the seller to confirm.
* Orders, prices, reservations, delivery fees and accounting are untouched.

## Decisions to confirm (owner)
1. **D2 catalogue curation.** Built as Option A: sellers create products, they start as PENDING_REVIEW and are sellable at once. To switch to Option B (only approved products linkable) change `_net_catalogue_requires_approval()` to return `true`.
2. **Staff review has no screen yet.** There is no platform-admin identity (blueprint Phase 3A). Until then staff approve or reject with `select _net_catalogue_approve('<product id>');` / `select _net_catalogue_reject('<product id>','reason');` from the SQL editor. The review queue is the table `network_catalogue_reviews`.
3. **Seed categories** (10 top-level groups) and units are a starting point. Edit freely.

## Before running on staging
1. phase28, phase35, phase36 must already be there (this file stops if not).
2. Run `schema/diagnostics/network_precheck.sql` and read it first (blueprint decision D1).
3. Run `phase55_network_catalogue.sql` once. Safe to run twice. **Do not re-run phase36 afterwards** (it would bring back the old function signatures); if that happens, run phase55 again.
4. `pg_trgm` is optional. Without it, only the "similar name" duplicate hint is skipped.

## Known limits
* One sell unit of an offer is assumed to be one shared pack (cost per unit uses that). Sell-unit mapping comes with phase56.
* No merge / unmerge, brand aliases, buyer mapping or image moderation yet (admin identity and Phase 6).
* The UI suite (`tests/network-ui`) was not run here; its setup script now also loads phase55. The new screens were syntax-checked, not exercised in a browser.
* The phase36 scenario check "another buyer does NOT see it (80)" searched the whole JSON text for "70", so a random id containing "70" could fail it. It now checks the price fields only.
