# Umova Supply Chain Network Expansion: Technical Development Blueprint

| | |
|---|---|
| **Document** | `NETWORK_EXPANSION_PHASE1_AUDIT.md` (kept under its original filename; it is now the authoritative blueprint) |
| **Status** | Blueprint plus implementation log. **Phases 2 to 7 (catalogue, pricing, administrators and profiles, delivery pricing, checkout, shipments, receipt and problems) are written and tested on a scratch database; nothing has been applied to any real database.** See Part C first. |
| **Source examined** | `pos-erp.zip` (unzipped read-only to a scratch folder) and the original Phase 1 audit |
| **Authority** | Part C is the current state and the next instruction. Part B is the blueprint. Part A is the preserved audit it builds on. Where Part A and the Part A.7 verification addendum differ, **A.7 wins** (it records what was re-checked against source). |

## How to read this document

| Part | Contents |
|---|---|
| **Part C** | **Implementation log (what has been built, deviations, known gaps) and the brief for the next AI session. Read this first.** |
| **Part A** | The original Phase 1 audit, preserved verbatim (A.1 to A.6), followed by **A.7 Verification addendum**: what was re-checked against the source, corrections, new findings and contradictions |
| **Part B** | The blueprint: Sections 1 to 14 |

### Label legend (used throughout Part B)

| Label | Meaning |
|---|---|
| **[IMPLEMENTED]** | Verified in the source code in the zip (file named). |
| **[REFERENCED]** | Used by the existing code or SQL, but its definition is **not in the zip** (base `lb_*` / `pos_*` DDL). Shape is inferred, not verified. Must be confirmed with `schema/diagnostics/network_precheck.sql` on a real database. |
| **[PROPOSED]** | Does not exist. Part of this blueprint. Names of tables, functions, columns and files marked this way are **proposals, not existing objects**. |
| **[OWNER]** | A decision that needs the owner's approval before the dependent work starts. |
| **[TECH]** | A technical decision the implementing developer or AI may make independently, using the stated default. |
| **[LEGAL]** | Needs review by a qualified Kenyan adviser. This document gives no legal advice. |

### Table of contents

- Part C: Implementation log and next step (read first)
- Part A: Preserved audit and verification addendum
- Part B, Section 1: Product vision and scope
- Section 2: Complete functional requirements
- Section 3: User journeys
- Section 4: Shared product catalogue architecture
- Section 5: Logistics pricing architecture
- Section 6: Order lifecycle and tracking
- Section 7: Database and technical architecture
- Section 8: ERP integration
- Section 9: Revenue and commercial architecture
- Section 10: Security and governance
- Section 11: UI/UX requirements
- Section 12: Implementation roadmap
- Section 13: Testing and acceptance checklist
- Section 14: Outstanding decisions

---

# PART C: IMPLEMENTATION LOG AND NEXT STEP (read first)

Last updated 2026-12-11. Source: `pos-erp.zip`, `phase55_changes.zip`, `phase56_changes.zip` and `phase57_changes.zip`, `phase59_changes.zip`, `phase60_changes.zip` and `phase61_changes.zip` and `phase62_changes.zip` (unzip over `pos-erp/`, in that order).

## C.1 Progress at a glance

| Phase | Blueprint item | State | Migration |
|---|---|---|---|
| 1 | Audit | **Done** (Part A) | none |
| 2 | Shared catalogue and discovery | **Built and tested on a scratch DB. Not applied anywhere.** | `schema/phase55_network_catalogue.sql` |
| 3 | Price comparison: price breaks, validity, compare by quantity, price history | **Built and tested on a scratch DB. Not applied anywhere.** (C.2b) | `schema/phase56_network_pricing.sql` |
| 3A | Admin identity, business profiles, locations, verification, audit log, catalogue staff tools | **Built and tested on a scratch DB. Not applied anywhere.** (C.2c) | `schema/phase57_network_admin.sql` |
| 4 | Logistics pricing and quotes | **Built and tested on a scratch DB. Not applied anywhere.** (C.2d). Legal review (5.13 / D18) must happen before go-live, not before testing | `schema/phase59_network_logistics.sql` |
| (7.11) `phase58` | Public consumer discovery | Not started. Needs the owner's D6, which is not in the uploaded copy | `phase58` (number kept free) |
| 5 | Checkout: the delivery quote goes onto the order | **Built and tested on a scratch DB. Not applied anywhere.** (C.2e). Only the quote part of the blueprint's `phase60` ("baskets + checkout + shipments"): no baskets, no shipments | `schema/phase60_network_checkout.sql` |
| 6 | Shipments and dispatch milestones | **Built and tested on a scratch DB. Not applied anywhere.** (C.2f). Trips with vehicle, driver and four milestones; no proof of delivery, no baskets | `schema/phase61_network_shipments.sql` |
| 7 | Buyer receipt (per line, optionally per trip), delivered trips, dispute replies and closing | **Built and tested on a scratch DB. Not applied anywhere.** (C.2g). Quantities only: no stock, purchase or invoice posting; no proof-of-delivery code; no baskets | `schema/phase62_network_receipt.sql` |
| 8 | ERP integration: stock in for the buyer, stock out for the supplier, purchase and sale records, invoice and payment status | **Next** (C.5) | `phase63` (indicative) |
| 9 | Performance; commercial | Not started | later (see 7.11) |
| M | Umova Market: shopper site, seller side (Orders, Products, Shop, Reviews), transporter vetting and delivery channels | **Built and tested on a scratch DB. Not applied anywhere.** (C.2h). No payments, no ERP posting, no staff screens | `schema/phase63_market_01..15` |

Run order on a real database (when the owner decides, after D1 and the precheck, including its new section 8): phase35, phase36, phase55, phase56, phase57, phase59, phase60, phase61, phase62. Never re-run phase36 or phase55 after phase56 (they recreate the older function signatures); re-run phase56. phase57 can be re-run on its own and replaces nothing from earlier phases.

## C.2 What Phase 2 delivered

**Database (`schema/phase55_network_catalogue.sql`)**
- 6 new locked tables (RLS on, no policies, no grants, same pattern as phase36): `network_categories`, `network_units`, `network_brands`, `network_products`, `network_product_barcodes`, `network_catalogue_reviews`. One sequence `network_product_seq` (codes `NP-000123`).
- `network_offers.network_product_id` (nullable link). Unique index: one live offer per seller per shared product (REMOVED offers do not count).
- Database-enforced rules: two live products cannot share an identity (`identity_key` partial unique index); one ACTIVE barcode belongs to one product (partial unique on GTIN-14).
- Seed data: 8 units, 10 top-level categories, the brand "Generic / Unbranded". Staff may edit.
- API functions (granted to `authenticated`, never `anon`): `network_catalogue_lookups`, `network_search_products`, `network_get_product`, `network_match_barcode`, `network_propose_product` (idempotent, phase35 ledger), `network_request_product_change`, `network_link_offer_product`, `network_unlinked_offers`, `network_offer_brands`, `network_offer_suppliers`.
- Replaced, backwards compatible: `network_publish_offer` (+`p_network_product_id`), `network_my_offers`, `network_search_offers` (+brand, supplier, in-stock, orderable, shared product, global category; output fields `network_product_id, network_code, brand, brand_id, catalogue_name, variant, net_content_qty, net_content_unit, pack_type, units_per_pack, base_dimension, price_per_base`; sort `unit_price`).
- Internal helpers (revoked from everyone): `_net_norm`, `_net_gtin14`, `_net_barcode_clean`, `_net_identity_key`, `_net_product_json`, `_net_product_has_barcode`, `_net_product_barcodes`, `_net_catalogue_requires_approval`, and the staff tools `_net_catalogue_approve(product, note)` and `_net_catalogue_reject(product, reason)`.
- App: `CatalogueMatch.jsx` inside `PublishSheet.jsx`; `FindStockPage.jsx` server-side filters, brand/supplier selectors, pack titles; helpers `packLabel`, `productTitle`, `perUnitText`.

## C.2b What Phase 3 delivered (`schema/phase56_network_pricing.sql`)

**One pricing rule.** `_net_price_for(offer, buyer, quantity, date)` returns a `network_price_quote` (unit price, line total, source `CONTRACT|TIER|BASE|QUOTE`, tier, problem `EXPIRED|NOT_STARTED|BELOW_MIN|NOT_MULTIPLE`, quantity needed). Search, compare, the order-sheet quote and `network_submit_order` all call it; there is no second copy. Whole-quantity tiers (the tier price applies to every unit). Tier = greatest `min_qty` not above the quantity and valid on the date; below the first tier the normal price applies. The buyer pays the **lower** of contract price and public (tier) price. Validity dates use the Africa/Nairobi calendar day (`_net_today()`).

**Tables and columns.** `network_offer_price_breaks` (UNIQUE `(offer_id, min_qty)`), `network_offer_price_history` (append-only: UPDATE, DELETE and TRUNCATE refused by triggers; no foreign key on purpose; kinds `BASE`, `TIER`, `TIERS_CLEARED`, `CONTRACT`; `original_network_product_id` kept as at write time), both locked. On `network_offers`: `order_multiple`, `valid_from`, `valid_until`, `delivery_terms` (500 chars), `units_per_sell_unit` (default 1; `price_per_base` now uses it). History is fed by triggers on offers, breaks and contract prices; existing offers get one starting `BASE` row (backfill).

**API (authenticated only, never anon).** New: `network_set_offer_price_breaks(offer, tiers jsonb)`, `network_set_offer_terms(offer, order_multiple, valid_from, valid_until, delivery_terms, units_per_sell_unit)` (every argument replaces the stored value), `network_compare_offers(offer_ids uuid[], quantity)` (2 to 4 offers), `network_price_history(network_product_id | offer_id, months)`, `network_quote_offer(offer, quantity)`. Replaced with only trailing optional parameters: `network_publish_offer` (+`p_price_breaks jsonb`: NULL keeps the stored breaks, `[]` removes them), `network_search_offers` (+`p_quantity`), `network_my_offers` (+price breaks and terms). `network_submit_order` keeps its signature; price, minimum, multiple and validity are decided by the server (a price sent by the browser is ignored). Internal, revoked: `_net_today`, `_net_price_for`, `_net_validate_tiers`, `_net_write_tiers`, `_net_tiers_json`, `_net_stock_band`, and the four history trigger functions.

**Rules enforced** (errors are `22023` with a readable sentence unless noted): at most 10 breaks; strictly increasing `min_qty`; non-increasing price; first break at or above the smallest order; every break at or below the normal price; price and quantity above zero; a break cannot end before it starts; breaks need a shown price (not request-price); smallest order must be a multiple of `order_multiple`; ended or not-started offers cannot be ordered (`P0411`); price history keeps contract rows only for the buyer they belong to and the seller who set them; the market range is returned only when at least 3 sellers contribute.

**Compare.** The server returns every number and the per-row "best" marks (`total`, `per_base`, `delivery`, `moq`). No overall winner. Unknown values never win. An offer that cannot be bought at the quantity (below its smallest order, not a multiple) shows the problem and the number needed, has no total, and never wins a price row. A row is marked only when at least two offers can be compared on it; cost per kg / L / piece is compared only within the same dimension.

**App.** `networkService.js`: `search({quantity})`, `quote`, `compareOffers`, `priceHistory`, `setPriceBreaks`, `setOfferTerms`, `publishOffer({priceBreaks})`. `networkHelpers.js`: `problemText`, `tierText`, `tiersFromRows`, `rowsFromTiers` added; **`compareBest` removed** (the server marks the best). `CompareSheet.jsx` rewritten (server-driven, up to 4 offers, uses the quantity typed on Find Stock). `FindStockPage.jsx`: "How many do you need?" box; every price and total is the server's at that quantity. `OfferSheet.jsx`: discount list ("the lower price applies to every unit"), multiples, validity, delivery terms, ended notice. `OrderSheet.jsx`: asks `network_quote_offer` as the quantity settles, shows the tier price and "applies from N"; the `expectedTotal` check (P0410) still applies. `PublishSheet.jsx`: quantity-discount editor (add / remove rows) and, under More options, multiples, items per selling unit, start and end dates, delivery terms.

**Tests (last run: all green).**
- `schema/tests/phase56_run.sh` builds fresh databases and prints: phase36 suite on a phase56 database **97/97**; phase55 suite on a phase56 database **103/103**; `phase56_scenarios.sql` **155/155**; and an upgrade check (an offer created under phase55 keeps working, gets exactly one starting history row, new columns default correctly). Phase56 applies twice without error. Not run: the 3 race checks of `phase36_run.sh`.
- `tests/network_helpers.test.mjs`: **12 pass**.
- `tests/network-ui` (jsdom, real screens, real functions on scratch Postgres): **14/14**, including a new test that the order sheet re-prices at the break and the order is charged that price. This suite had never been run before (C.4 of the last log); it needed three changes: `setup_db.sh` loads phase56; the bridge JSON-encodes every `jsonb` argument (`p_lines, p_price_breaks, p_tiers, p_changes`) like the real client; the Compare test waits for the server's answer.
- Two existing checks were adjusted, not weakened: the phase55 "public functions: signed-in yes, anon no" check now looks functions up by name (it listed signatures that phase56 replaces); the phase36 check that search output contains no `"quantity"` key stayed as is, and the new search field is therefore named `quote_qty`.

## C.2c What Phase 3A delivered (`schema/phase57_network_admin.sql`)

**Platform administrator identity (7.7, option A).** `network_admins` (one row per administrator, keyed by the ordinary Supabase `auth.users.id`; roles `SUPPORT`, `CATALOGUE`, `LOGISTICS`, `FINANCE`, `SUPER`; `is_active`). One gate, `_net_admin(roles)`, is the first line of every `network_admin_*` function. It refuses unless the caller is signed in, the session is **not** a business (POS) session (`is_pos_session()`), the caller has an **active** administrator row, and the role is allowed (SUPER passes every role check). Every refusal is the same words (`Not allowed.`, 42501), so a business learns nothing about who the administrators are. An administrator can never be staff of a business: a trigger refuses the row, and every action on a business checks again that the administrator is not staff of that business. The **first** administrator is created by hand in the SQL editor (the file header gives the statement); there is deliberately no function that makes the first one. Only SUPER manages administrators; nobody can change their own access, so at least one SUPER always remains.

**Audit.** `network_audit_log` is append-only (a trigger refuses UPDATE, DELETE and TRUNCATE). Every administrator write adds one row: who, which business, action, entity, before and after values, reason. A refused action writes nothing.

**Business profile.** `network_business_profiles` (one per business; backfilled for every existing business with the business name, nothing public, not verified). The business edits name, description, logo link (https only), business types (up to 8 labels), trade roles (`BUYER`, `SUPPLIER`, `CARRIER`), whether any business may see the profile (`public_listing`), whether the phone number is shown, opening hours. **Verification and participation are not parameters of any business function**, and a trigger refuses any change to the verification fields outside the verification functions, even from the table owner. What other businesses see (`network_supplier_profile`): name, description, logo, types, roles, a `verified` yes/no, the **town and county** of the main place, opening hours, and the phone only if the owner allowed it. Never coordinates, never address words. A business that is not publicly listed is visible only to businesses it is connected with; a hidden business and a missing one give the same answer.

**Places (5.3).** `network_business_locations`: a map pin is required (latitude and longitude, 6 decimal places, any point on earth), name, optional address words, county, town, one main place (exactly one while any place exists, enforced by a partial unique index and a lock), a "sends goods from here" flag, pin source (`PIN`, `ADDRESS`, `MANUAL`), `verified_at`. Up to 20 per business. Moving the pin clears `verified_at`. Removing is soft (`is_active = false`) so later quotes can keep pointing at the row; removing the main place hands the main mark to the oldest remaining place.

**Verification.** `network_verifications`: a business submits 1 to 10 documents (`kind` + `ref`, where `ref` is the file name or link the business already keeps) and an optional note; only one can wait at a time; it can be withdrawn. A SUPPORT or SUPER administrator approves or rejects (a rejection needs a reason). Approval sets an expiry (the setting `verification.validity_days`, default 365, or a date the administrator gives). An approval past its expiry reads as `EXPIRED` everywhere with no scheduled job. A verified business cannot apply again until it expires; a rejected or expired one can.

**Catalogue staff tools (replaces the SQL-editor use of phase55's helpers).** `network_admin_catalogue_queue`, `network_admin_catalogue_approve`, `network_admin_catalogue_reject` (role CATALOGUE or SUPER). They call the unchanged phase55 helpers, record the administrator on the product and the review item, and audit with before and after. The helpers stay revoked from everyone else.

**Settings.** `network_settings` (key, value). Read by any administrator; written only by SUPER, only for known keys (today one: `verification.validity_days`, 30 to 1095), with a reason; the change history is the audit log.

**API (authenticated only, never anon), 22 functions.** Business: `network_my_profile`, `network_save_my_profile`, `network_supplier_profile`, `network_my_locations`, `network_save_location`, `network_remove_location`, `network_my_verification`, `network_submit_verification`, `network_withdraw_verification`. Administrator: `network_admin_me`, `network_admin_admins`, `network_admin_set_admin`, `network_admin_businesses`, `network_admin_verification_queue`, `network_admin_verification_decide`, `network_admin_verify_location`, `network_admin_audit`, `network_admin_catalogue_queue`, `network_admin_catalogue_approve`, `network_admin_catalogue_reject`, `network_admin_settings`, `network_admin_set_setting`. Internal, revoked: `_net_admin`, `_net_admin_not_staff`, `_net_admin_audit`, `_net_verification_state`, `_net_setting_int`, `_net_location_json`, `_net_locations_json`, `_net_profile_json` and three trigger functions. Nothing earlier is replaced or changed.

**Who can call what.** Business functions use existing permission keys only: changing the profile, places and verification needs `settings.manage`; reading needs one of `settings.manage`, `purchases.create`, `inventory.view`, `products.manage`; reading another business's public profile needs `purchases.create`, `inventory.view` or `products.manage`. Administrator roles: SUPPORT (businesses, verification, places, audit), CATALOGUE (catalogue review), SUPER (everything, plus administrators and settings), LOGISTICS and FINANCE (can sign in and read settings; they own no action yet).

**App.** `networkService.js`: `myProfile`, `saveProfile`, `supplierProfile`, `myLocations`, `saveLocation`, `removeLocation`, `myVerification`, `submitVerification`, `withdrawVerification`. `networkHelpers.js`: `parseCoordinate`, `verificationText`, `docsFromRows`, `typesFromText`, `TRADE_ROLES`, `DOC_KINDS`. New: `pages/NetworkProfilePage.jsx` (route `/pos/network/profile`, "My Business Profile", needs `settings.manage`; profile form, places list with "Make main" and "Remove", verification card), `components/network/PlaceSheet.jsx` (add or change a place; "Use my location" or type the numbers), `components/network/VerifySheet.jsx`. `networkKit.jsx` gained a shared `Toggle`. A "My Business Profile" card was added to the Network home (shown only to people with `settings.manage`) and to the Network menu. **There is no administrator screen.**

**Tests (last run: all green).**
- `schema/tests/phase57_run.sh` builds fresh databases and prints: phase36 suite on a phase57 database **97/97**; phase55 suite **103/103**; phase56 suite **155/155**; `phase57_scenarios.sql` **125/125**; and an upgrade check (businesses and an offer that existed under phase56 keep working; every business gets a profile with the name copied, none public, none verified; no administrator exists until one is made). phase57 applies twice without error. It adds `phase57_stubs.sql` (scratch only): `auth.uid()` and `is_pos_session()` read test settings; `pos_staff` and `auth.users` have only the columns phase57 reads.
- The scenarios cover: the locked tables and grants; the administrator gate (a business session is refused even when the signed-in user is an administrator; non-administrator, signed-out, inactive and wrong-role users are refused; identical refusal wording; administrators and business staff cannot overlap); managing administrators; profile save and validation; verification cannot be changed by the business (direct table write refused for a business, and by trigger even for the table owner); places (pin required, one main, edit only your own, moving the pin clears the mark, soft remove, limit of 20); what other businesses can and cannot see; the whole verification journey including expiry; the audit log (every action recorded with before and after, cannot be changed); the catalogue tools; settings; the business list.
- **Deliberate breakage check.** Six safeguards were broken one at a time in a copy of the migration and the scenarios were re-run: no business-session check in `_net_admin`; no active check; no profile guard trigger; no staff-conflict check; no audit lock; a latitude leak in the public profile. Each was caught by at least one failing check. This shows the tests notice those breaks; it is not a proof that no other break could slip through.
- `tests/network_helpers.test.mjs`: **15 pass**. `tests/network-ui` (jsdom, real screens, real functions on scratch Postgres): **17/17** (three new: owner saves the profile and adds, moves and removes places; apply, withdraw, re-apply and see an approval made through the real administrator function; a person without `settings.manage` can look but not change). `setup_db.sh` now loads `phase57_stubs.sql` and phase57; the bridge JSON-encodes `p_contact_visibility`, `p_opening_hours`, `p_documents`.
- `schema/diagnostics/network_precheck.sql` has a new section 8: what phase57 requires (run it read-only on staging first).

## C.2d What Phase 4 delivered (`schema/phase59_network_logistics.sql`)

**What it does.** A buyer asks "what will delivery cost for these items from this supplier to this place?" and gets one answer: goods, delivery (with its lines), landed total and landed cost per unit. Umova sets the vehicle types and rates; suppliers do not set delivery prices. Nothing is ordered or charged yet (C.5).

**The calculation (blueprint 5.8, written as one function).** (1) every line is priced by the existing pricing rule `_net_price_for` (so tier prices and contract prices apply); (2) weight and volume of the load are the sum of unit weight and unit volume times quantity (the seller's own offer value wins over the shared product's); (3) the road distance comes from a cache (administrator-entered or, later, an Edge Function); (4) for each active vehicle category with a rate in force today: vehicles needed = the larger of weight and volume divided by capacity, rounded up; skip if above `max_vehicles_per_order`; trip cost = the larger of `min_charge` and `base_fee + rate_per_km x K`, where K is the distance once (`ONE_WAY_BILLED`) or distance x (1 + `return_factor`) (`ROUND_TRIP`); (5) add the active adjustments (percentage of the trip cost, or a fixed amount) per vehicle; (6) the cheapest total wins, a tie keeps the smaller vehicle; (7) if the supplier set a free-delivery amount and goods reach it, the buyer is charged 0 and sees only "supplier pays".
Worked examples checked by the scenarios: A (18.4 km, round trip, 40 units at 250, 600 kg, light pickup) goods 10,000, delivery 1,956, total 11,956, 298.90 a unit; B (2,400 kg) one truck 4,028 beats three pickups 5,868; a bulky 5 m3 load takes two pickups (3,912); C (+15% remote area) delivery 2,249.40, total 12,249.40; E (free delivery at 15,000) charged 0, supplier bears 1,956, never shown to the buyer.

**Says what is missing, never guesses.** `network_quote_delivery` returns `{ok:false, reason, message}` for the normal cases: `PRICE_PROBLEM`, `COLLECTION_NOT_ALLOWED`, `NOT_SET_UP`, `BELOW_MIN_GOODS`, `SELLER_NO_DISPATCH_POINT`, `LOAD_UNKNOWN`, `DISTANCE_UNAVAILABLE`, `DISTANCE_NOT_SERVED`, `LOAD_TOO_BIG`. Bad input and "not yours" raise (22023, 42501, P0411). A straight-line estimate x road factor is used **only** when the policy says so (default off) and is labelled `estimated`.

**Tables (6, all locked).** `network_vehicle_categories`, `network_vehicle_rates` (dated; never edited: a new rate closes the one in force and replaces a scheduled one; an overlap trigger), `network_delivery_adjustments` (conditions `REMOTE_AREA`, `HEAVY_LOAD`, `BULKY_LOAD` only), `network_delivery_policies` (dated; one in force never changes), `network_distance_cache` (3-decimal key, 90 days), `network_delivery_quotes` (a snapshot with a private part; valid 30 minutes by default; same question returns the same quote; 200 a day per buyer). New columns: `unit_weight_kg`, `unit_volume_m3` on `network_products` and `network_offers`; `collection_allowed`, `free_delivery_threshold` on `network_business_profiles`.

**API (22 functions: 13 for signed-in users, 7 internal, 2 service-role).** Seller: `network_my_delivery_settings`, `network_set_delivery_settings`, `network_offer_load`, `network_set_offer_load`. Buyer: `network_quote_delivery`, `network_get_delivery_quote` (own quotes only; a missing quote and someone else's look the same). Administrator (LOGISTICS or SUPER; CATALOGUE may also set a product weight): `network_admin_logistics`, `_save_vehicle_category`, `_save_rate`, `_save_adjustment`, `_save_policy`, `_set_distance`, `_set_product_load`, every change with a reason and an audit row (before and after). Service role only: `network_distance_origin`, `network_record_distance`.

**What a buyer sees / never sees.** Goods, delivery lines, total, per unit, the vehicle name and count, load, distance in km (0.1) with its source and an "estimated" flag, and when the quote expires. Never: the supplier's coordinates, place name or id, the rates, base fee or minimum, the policy, any amount a supplier bears, or the private part of the snapshot.

**App.** `networkService`: `myDeliverySettings`, `saveDeliverySettings`, `offerLoad`, `setOfferLoad`, `quoteDelivery`, `deliveryQuote` (the last two have no screen yet). Helpers `parseLoadInput`, `parseFreeDelivery`. Screens: a "Delivery and collection" card on My Business Profile (collection on or off, free-delivery amount, a note when no place sends goods); weight and size fields under "More options" in `PublishSheet`. **No buyer-facing screen.**

**Tests (last run: all green).**
- `schema/tests/phase59_run.sh`: phase36 suite on a phase59 database **97/97**; phase55 **103/103**; phase56 **155/155**; phase57 **125/125**; `phase59_scenarios.sql` **105/105**; upgrade check OK (an offer from before still searches; no vehicles, rates or policies are invented; new columns empty).
- Scenarios cover: locked tables and grants; the LOGISTICS gate (SUPPORT, non-administrator, business session refused; CATALOGUE may set a product weight; SUPER passes); NOT_SET_UP before setup; every worked example above; dated rates (past refused, supersede, no gap, chaining, overlap trigger even by direct insert); policy rules; adjustments (unsupported conditions refused; case-insensitive match; heavy-load fixed amount); distance cache expiry, estimate only when allowed, source labels, service-role feed; collection off; free delivery and what is hidden; seller load override and removal; one supplier per quote; own offer refused; another business's place refused; quote privacy (text search for coordinates, place name, rate, private, borne amount, SKU); quote read-back only by its buyer; quote expiry; 200 a day cap; audit rows.
- **Deliberate breakage check:** 15 safeguards were broken one at a time in a copy of the migration and the scenarios re-run: buyer sees the private part; anyone can read any quote; expired distance used; estimate always allowed; daily cap off; past rate allowed; free delivery leaks the supplier's cost; wrong role on the logistics gate; return trip ignored; rate gap not closed; minimum goods ignored; another business's place usable; missing load guessed; vehicle limit ignored; overlap trigger off. All 15 were caught. (One was missed at first, "past rate allowed", because another guard hid it; a test for a category with no rate was added and it is now caught.)
- `tests/network_helpers.test.mjs`: **17 pass**. `tests/network-ui`: **19/19** (two new: delivery choices; weight and size on the publish sheet).
- Bugs the tests found in my first draft and fixed: a free-delivery quote still showed the delivery amount in its lines and gross (it now shows no amounts at all); a rate replaced after a scheduled rate left a one-day gap.

## C.2e What Phase 5 delivered (`schema/phase60_network_checkout.sql`)

**What it does.** A buyer can place a delivery order that carries the platform's delivery quote (C.2d) instead of the supplier's flat fee. `network_submit_order_quoted(client ref, lines, quote id, address, note, expected total)`. The server checks that the quote is the buyer's, not expired, for this supplier, used for no other order (a unique index too), for exactly the same offers and quantities, and that the goods now cost what they cost when quoted. Otherwise error **P0414** with a sentence a person can read, and nothing is created. The order's delivery fee becomes the quoted charge (0 when the supplier pays); total = goods + that charge; the usual `expected_total` check (P0410) still applies.

**One copy of the order rules.** phase56's `network_submit_order` body moved into an internal `_net_submit_order_core`; both public functions call it. `network_submit_order` (6 arguments) keeps its signature and its behaviour; an order placed without a quote hashes exactly as before, so a retry that straddles the upgrade still returns the same order (tested).

**Kept on the order.** New locked table `network_order_delivery` (the whole quote, including the part only the system sees: rate and policy ids, what the supplier bears) and a nullable `network_orders.delivery_quote_id`. `network_order_delivery_view(order_id)`: the buyer sees the same breakdown the quote showed; the supplier sees vehicle, count, load, distance (km), what the buyer was charged, what the supplier bears, and the destination county and town; neither sees rates, the policy, coordinates, or the other side's place names.

**App.** `networkService`: `submitQuotedOrder`, `orderDelivery`. The order sheet asks for a quote when the buyer chooses delivery and has a saved place; if one comes back it shows **one** delivery price (delivery or "Free", cost each delivered, total with delivery) and sends the quoted order; if not (not set up, no distance, no weight, no saved place, no connection), it behaves exactly as before with the supplier's fee. A stale quote (P0414) is explained in words and a new one is asked for. `network_order_delivery_view` has no screen yet.

**Tests (last run: all green).** `schema/tests/phase60_run.sh`: phase36 97/97, phase55 103/103, phase56 155/155, phase57 125/125 and phase59 105/105 on a phase60 database; `phase60_scenarios.sql` **41/41**; upgrade check OK (an order placed under phase59 and retried after phase60 returns the same order, with its flat fee kept, and no delivery record is invented). Helpers 18 pass. Screens **20/20** (new: a delivery order with a quote, an expired quote explained and renewed, the order carries the quote).
Scenarios cover: lock and grants; old-style orders unchanged (flat fee, replay, hash, collection); example A as an order (delivery 1,956, total 11,956); P0414 for expired, already used, other quantities, other item with the same goods total, made-up quote, another business's quote, goods price changed; P0410 for a wrong expected total with the quote left unused; free delivery (E): buyer pays 15,000, supplier bears 1,956 kept on the order, buyer view hides it, supplier view shows it; views closed to other businesses and to orders without a quote; confirm keeps the quoted delivery; order lists and order detail carry no private part.
**Deliberate breakage check:** 12 safeguards broken one at a time and the scenarios re-run: expiry ignored, lines not compared, quote reusable, goods change ignored, platform charge not applied, anyone's quote usable, supplier view leaking the private part, buyer view leaking it, view open to anyone, supplier-borne amount lost, idempotency hash changed, and the items/quantities comparison switched off in both of its parts. All were caught. Three were missed at first because other guards hid them (expiry, lines, reuse); tests that isolate each were added and now catch them.

## C.2f What Phase 6 delivered (`schema/phase61_network_shipments.sql`)

**What it does.** After a supplier marks a delivery order as sent, the supplier records one or more trips (vehicle, driver name and phone, expected date, note) and moves each trip through milestones. Both sides read the trips; the buyer sees the driver name and phone for that order only.

**Tables (locked: RLS on, no policies, no direct grants).** `network_shipments` (status `DISPATCHED`, `IN_TRANSIT`, `ARRIVED`, `OUT_FOR_DELIVERY`; `UNIQUE(order_id, shipment_no)`; driver phone checked `^\+?[0-9 ]{7,16}$`) and `network_shipment_events` (append-only: a trigger refuses update and delete with 42501).

**Functions.** `network_add_shipment(order, client ref, vehicle, driver name, driver phone, expected date, note)`: supplier with `sales.create`; delivery orders only (else 22023); order must be DISPATCHED (else P0413); at most 10 trips; retry-safe through the phase35 ledger (kind `network_shipment`). `network_update_shipment(shipment, status, note)`: supplier only; DISPATCHED to IN_TRANSIT; IN_TRANSIT to ARRIVED or OUT_FOR_DELIVERY; ARRIVED to OUT_FOR_DELIVERY; the same status again is a quiet no-op; order must be DISPATCHED or PARTIALLY_RECEIVED. `network_order_shipments(order)`: buyer and supplier read trips and their events; no staff or business ids. Order status, `network_dispatch_order` and `network_get_order` are not changed. Rollback is in the file header.

**App.** `networkService`: `orderShipments`, `addShipment`, `updateShipment`. `utils/networkHelpers.js`: `shipmentLabel` (wording differs by side), `nextShipmentSteps`, `parseDriverPhone`. New `components/network/ShipmentPanel.jsx`, shown inside `OrderDetail`: for both sides, "How delivery was priced" (through `network_order_delivery_view`, shown only if the order carries a quote; the buyer sees the same breakdown as at checkout, the supplier also sees what they pay, vehicle, load and area) and "Delivery trips". The supplier gets "Add a delivery trip" (retry-safe reference, double tap makes one trip) and the next-milestone buttons; the buyer gets a "Call the driver" link and no buttons.

**Tests (last run: all green).** `schema/tests/phase61_run.sh`: phase36 97/97, phase55 103/103, phase56 155/155, phase57 125/125, phase59 105/105, phase60 41/41, then phase61 **40/40** and the upgrade check (an order dispatched before the upgrade accepts a trip after it; nothing invented). Helper tests 19 pass; screen tests 21 pass (incl. the trips test). **Deliberate breakage check:** 13 safeguards broken one at a time in the migration (permission, delivery-only, status gate, transition table, same-step no-op, trip limit, history guard, buyer write, others' orders, among them) and every one was caught by at least one check.

## C.2g What Phase 7 delivered (`schema/phase62_network_receipt.sql`)

**Why.** phase36 created the column `network_order_lines.qty_received` and the statuses PARTIALLY_RECEIVED and RECEIVED, but no function ever set them, so every order stayed "sent" for ever and a dispute could be raised but never answered or closed. (The earlier C.2f and C.5 text that spoke of an "existing receipt function" was wrong and is corrected.)

**Receipt.** `network_receive_order(order, client ref, lines, note, trip)`: buyer only (`purchases.create` or `inventory.receive`). No lines means everything sent and not yet received. At most what was sent and not received; unknown, repeated, negative or all-zero lines are refused (22023); retry-safe through the ledger. Naming a trip marks it DELIVERED (new last trip status; only this function sets it; the supplier cannot move a delivered trip). Status after a receipt comes from the quantities (`_net_receipt_status`): RECEIVED when everything confirmed was sent and received; DISPATCHED when everything sent so far is received but more is still to be sent (the supplier can "send more"); PARTIALLY_RECEIVED when part of what was sent is outstanding. A DISPUTED order cannot be received until closed (P0413).

**Problems.** New locked append-only table `network_dispute_messages`. `network_dispute_say` (either side, while DISPUTED, 1 to 500 characters, 30 per problem), `network_dispute_resolve` (buyer only, needs a note, puts the order back to the status its quantities say), `network_order_dispute` (both sides: reason, state OPEN, RESOLVED or NONE, messages of the latest problem only). `network_dispute_order` (phase36) is unchanged and still raises the problem.

**App.** `ReceivePanel` ("We received the goods": quantities start at what is outstanding, optional trip, note) and `DisputePanel` (reason, thread, message box, buyer-only "The problem is settled") inside `OrderDetail`; service wrappers `receiveOrder`, `orderDispute`, `disputeSay`, `disputeResolve`; helpers `outstandingQty`, `receiptLines`.

**Tests (last run: all green).** `schema/tests/phase62_run.sh`: phase36 97/97, phase55 103/103, phase56 155/155, phase57 125/125, phase59 105/105, phase60 41/41, phase61 40/40, then phase62 **54/54** and the upgrade check (an order dispatched before the upgrade can be received after it; a retry answers the same and receives once; nothing invented). Helper tests 20 pass; screen tests 23 pass (two new: receipt with a trip and a double tap; the problem thread across buyer and supplier). **Deliberate breakage check:** 24 safeguards broken one at a time (including side checks, over-receipt, status gates, foreign lines and trips, retry safety, message limit, old thread hidden, grants); 4 were first missed because the tests were too weak and were fixed, and all 24 are now caught.

## C.2h Umova Market: the shopper site and the My Business (seller) side (added 2026-12-11)

A separate consumer marketplace built beside the B2B network. It is its own set of `market_*` tables and functions; it reads the network's tenants and products but never changes any network table. **Built and tested on a scratch database only. Nothing has been applied to any real database or Supabase project.**

**Files (pos-erp):** `schema/phase63_market_01_schema.sql` to `phase63_market_06_transport.sql` (06 transport; 05 is reference data only), `services/marketService.js`, `utils/marketHelpers.js`, `pages/MarketShopPage.jsx`, `MarketListingsPage.jsx`, `MarketOrdersPage.jsx`, `MarketReviewsPage.jsx`, `pages/workspaces/MarketWorkspace.jsx`, `tests/market_helpers.test.mjs`; edited `POSApp.jsx` (5 routes) and `navigation/navConfig.js` (menu "Umova Market", route permissions). The file names say `phase63_market_*` because the number was free; **the ERP integration phase in C.5 is still called phase63 in this document. Rename one of them when it is written** (suggest `phase64_erp_*` for the ERP work). Run order: after phase62; the six files in order; they are re-runnable. They are byte-identical to the buyer site's `integration/sql/0001` to `0006`.

**The buyer site** is delivered separately (`umova_market_platform.zip`: React + Vite, demo data by default, Supabase adapter when `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` are set; English by default with an English|Kiswahili switch).

**What it does.**
- Shoppers search and compare shops by price, rating and straight-line distance (rounded to 0.5 km) from the shop's private pin. Basket, one checkout, one order per shop. Checkout can be repeated safely (client reference) and refuses with the new total if prices changed.
- Three ways to receive goods per shop: shopper collects; shop delivers; shopper's own vetted independent transporter. The platform never sets, guesses or adds a transport charge; it stays "to be agreed" and is left out of the known total.
- A transporter is chosen from a vetted list (name, vehicle type and number, rating, distance from the shop). Vetting is by `market_transporter_review`, callable only by the service role. The transporter is recorded as responsible for the goods from the moment the shop hands them over; lost / damaged / late reports and ratings are stored against the transporter. Phone numbers are shown only after the shopper has chosen.
- Seller screens (My Business, menu "Umova Market", capability `network` reused, no new capability): Orders (accept, prepare, ready, dispatch or hand over, decline with a reason), Products (sell an item from My Items, category, bulk prices, pause), Shop settings (town, county, pin, collection, delivery and fee, public switch), Reviews (one reply per review). Permissions use existing keys only (`products.manage`, `settings.manage`, `sales.view`, `sales.create`).
- Never shown to shoppers: SKU, cost, the shop's normal selling price list beyond the listed price, exact stock, address words, exact coordinates, other shoppers' data. Reviews carry no shopper identity.

**Tests run (all on scratch Postgres 16):**

| Check | Result |
|---|---|
| Market SQL scenarios (`umova-market/integration/tests`) | 164 of 164 pass; migrations apply twice |
| Same SQL applied on top of the real network schema (phases 35, 36, 55 to 62) | applies cleanly, no name clashes |
| Seller screens in jsdom against the real functions (`market.test.jsx`, 5 tests) | 5 of 5 pass, 3 consecutive runs: shop settings (refuses a missing town; viewer cannot save), products (sell, bulk price refused above normal price, pause and show), full order with a transporter (shopper orders, shop accepts, marks ready, hands to transporter; shopper receives, rates, reviews; shop replies once), decline needs a reason and frees the stock, viewer sees no buttons |
| Buyer adapter against SQL | all 23 RPC names exist and every parameter name matches (checked by script); seller service likewise |
| Buyer site: unit tests 13, Playwright end-to-end | all pass (3 channels, transporter picker, Kiswahili, phone layout, no console errors) |
| Existing network UI tests | 23 of 23 pass (re-run after this work) |
| `tests/market_helpers.test.mjs` | 9 of 9 pass |
| Bundle of the five new pages with the test bundler | builds |

**Not verified (say so to the owner):**
- No real database and no live Supabase project; the Supabase adapter has never talked to one. Row-level and grant behaviour was checked on a scratch database with test settings standing in for sign-in.
- Distance is straight-line, not by road; there is no map tile or map pin picker (coordinates are typed).
- No staff screen for approving transporters or moderating reviews (done by SQL as service role), and no transporter "my jobs" screen.
- No payments, and no posting of a market order into the ERP (stock out, sale, invoice). Stock is reserved inside the market tables only.
- Market SQL tests were not mutation-tested (no check that each test fails when the rule it covers is broken).
- Kiswahili text has not been reviewed by a native speaker.
- Seller screens were tested in jsdom only: not on a phone, not in a real browser, not through `vite build` of the whole pos-erp app.
- Three node tests in the pos-erp copy fail and were failing before this work: `tests/branding.test.mjs` (missing export `computeOutputSize`), `tests/permissions.test.mjs` (missing export `ALL_PERMISSIONS`), `tests/routeGuards.test.js` (reports "UNGUARDED sell"; the five new market routes are guarded). Not fixed.

**Next steps for Market (owner's choice):** staff screen for transporter vetting and review moderation; transporter jobs screen; posting market orders to the ERP (together with C.5); real Supabase wiring and a pilot with a few shops; road distance and a map.


### C.2h-2 Go-live work, step 1 (2026-12-11): search-engine pages and product photos

- **SQL (re-runnable, appended to the Market run order):** `phase63_market_07_seo.sql` (`market_sitemap_data`: ids, names and change times of what shoppers can already see; open to anonymous visitors) and `phase63_market_08_images.sql` (`market_set_listing_image`, folder helper, and, only where Supabase Storage exists, the `market-images` bucket and three policies). `phase63_market_03` was edited: `market_my_listings` now also returns `image_url`. Run order after phase62: phase63_market_01 to 08. Identical to the shopper site's `integration/sql/0001` to `0008`.
- **Photos:** stored in a public bucket, one folder per shop named by the shop's PUBLIC id (never the tenant id), 2 MB, jpeg/png/webp, writes limited to the shop's own folder, link accepted only for an address inside that folder. My Business Products screen has Add / Change / Remove picture.
- **Search pages (shopper site, Vercel):** `api/page.js` (product and shop pages with their own title, description, canonical, Open Graph, JSON-LD; real 404 + noindex for unpublished; database outage = plain app, uncached), `api/sitemap.js`, `api/robots.js`, `vercel.json`, normal URLs instead of `#/`. A production build stops if the database settings or `SITE_URL` are missing, so demo data cannot reach production.
- **Tests:** Market SQL 177 of 177 (new: sitemap = exactly what search shows, pause drops out, no private fields, anon access, photo folder rules incl. other shop's folder, tenant id as folder, wrong bucket/host/type refused, other shop cannot change it, permission needed); seller screens 6 of 6 in jsdom (new: picture add/refuse/remove, the upload path uses the public id; the upload itself is a stand-in); shopper site 13 unit + 11 SEO tests + Playwright end-to-end all pass with the new URLs; existing network screens 23 of 23; market helpers 9 of 9. One timing-sensitive screen test failed twice in about 25 runs under load before the waits were lengthened; 0 failures in 8 runs after.
- **NOT verified:** the functions on real Vercel; Supabase Storage policies on a real project (only created on a minimal storage schema, and the upload is faked in tests); photo resizing (none: 2 MB limit only); Google Rich Results test, Search Console, indexing and page speed; images in search cards/OG on real data. Estate (street words) is still shown to shoppers by the market's design but is kept out of the search page tags and structured data.
- **Still open from the go-live plan:** notifications, transport quote approval, PostGIS + map, Android (Capacitor), ERP posting (phase 64, waiting on the real `lb_*` table definitions), staff screens, staging/production setup and CI.

### C.2h-3 One business profile (2026-12-12)

Audit finding (owner's phone screenshots): **My Market Shop** repeated what **My Business Profile** already holds: name, description, type, opening hours, phone, town and county, map pin, "collect". Fixed so the business is edited in ONE place.
- **Where each thing now lives.** My Business Profile (+ its places, + the business phone in settings): name, description, logo, type, hours, phone, town, county, pin, "Buyers may collect from me". My Market Shop: public switch, share-my-pin, show-phone-to-shoppers, pickup note, estate or street words, "I deliver" with the market's own fee and note. The market page shows the Business Profile values read-only with a "Change there" link and says exactly what is missing before the shop can be shown.
- **SQL:** `phase63_market_03` edited (new `_mkt_identity`, `_mkt_sync_identity`, short `market_save_profile`, `market_my_profile` with `business` and `missing`); new `phase63_market_09_single_profile.sql` (drops the old long `market_save_profile`, triggers on `network_business_profiles` and `network_business_locations`, `market_refresh_profile`, one-time fill that keeps an old market value where the Business Profile has none). **On staging: re-run 03, then 09.** Run order after phase62 is now 01 to 09.
- **Safety:** values are tidied to the market's limits (length, https logo, phone format, impossible pin) so nothing typed in the Business Profile can make the market fail; the triggers swallow any market-side error so they can **never block saving the Business Profile**; a place lost = shop goes private; the Business Profile's address words are never copied (estate is only what is typed on the market page).
- **Visible effect on an existing shop:** the market shop name, type, town and hours now follow the Business Profile (in the owner's test shop the name changes from the market-only name to the Business Profile name). Edit them in My Business Profile.
- **Tests:** Market SQL 191 of 191 (incl. sync, clearing a field, deleted place, untidy values, one-time fill kept in a manual check); seller screens 6 of 6; helper tests 9 of 9; network screens 23 of 23.
- **Not verified:** on a real Supabase project; the trigger on a Business Profile with real RLS and real data; a changed business phone only reaches the market when the shop page is opened or saved (no trigger on the core tenants table, by choice). Other pairs checked and kept separate on purpose: Network My Offers vs Market Products, Network My Orders vs Market Orders, B2B delivery rates vs the market's flat fee.

### C.2h-4 Maps (2026-12-12)

Requested: map tools for buyer (where is the shop, track delivery), seller (where is the delivery or the buyer) and delivery. Tiles: free OpenStreetMap-based, MapLibre (configurable with `VITE_MAP_STYLE_URL`, e.g. a MapTiler free-tier style).
- **SQL `phase63_market_10_maps.sql`** (run after 09): `market_shops_in_view` (visitors; only shops that share a pin; rounded to 3 decimals; area limited to 6 degrees); `market_set_delivery_pin` (shopper, open delivery orders); `market_share_location` / `market_stop_sharing_location` (the shop for its own delivery, or the transporter assigned to the order, only while goods are on the way; one latest point per order, 3 s throttle, deleted automatically when the order leaves "on the way"); `market_track_order` (shopper); `market_seller_order_map` (the shop that owns the order); `market_transporter_jobs` (assigned approved transporter: pick-up point, shopper name, phone, address, drop pin, no prices). Who sees what: drop pin = shopper, that order's shop, that order's transporter; vehicle point = shopper and shop of that order, hidden after 15 minutes without update (position not returned); exact shop point = the shop and the assigned transporter for READY/on-the-way jobs. The event log records that a pin was set, never the point. Distances are straight-line, with a road figure labelled "estimate" (x1.3); no routing service.
- **Buyer site:** `GeoMap` (lazy-loaded), Home map card (shops in view, tap a pin to open the shop), shop page map + Directions link (opens the phone's maps app, no key), Orders "Delivery place on a map / Track my delivery", new `/deliveries` page for transporters, link from Account.
- **My Business (pos-erp):** `components/market/GeoMap.jsx`, `utils/mapKit.js`, `OrderMapPanel.jsx` (Show on map, Share my location), tap-to-pin in My places (`PlaceSheet`, numbers still available). **Needs `npm i maplibre-gl@4.7.1` in the `src` project** (the pos-erp copy imports it).
- **Tests:** Market SQL 227 of 227 (36 new, incl. privacy, stale point, cleanup, transporter isolation; 3 of 3 deliberate breakages caught); buyer unit 19 + seo 11 + config 3; buyer browser test `tests/maps_e2e.mjs` 18 of 18 with a real MapLibre map in headless Chromium (tiles blocked), including no-WebGL fallback; seller screens 7 of 7 (maplibre replaced by a recording stand-in); network screens 23 of 23 (tap-on-map pin added); helpers 9 of 9. The older `tests/e2e.mjs` reports console errors only because map tiles are blocked on the test machine.
- **Not verified:** real tile loading and look of the map; any phone (GPS accuracy, battery, permission prompts); live sharing over a real network; browsers cannot track in the background (screen on, page open; Android app later); PostGIS not used (bounding-box index + straight-line maths is enough at this size; revisit with thousands of shops); no road routing/ETA (needs a routing service, e.g. self-hosted OSRM: your decision, it can cost money); shopper drop pin is set after the order is placed (not inside checkout); transporter "arrived" step and in-app navigation not built; new texts are English only until the Kiswahili review; run SQL on staging first.

### C.2h-5 Places and saved places (MAP.md steps A and B, 2026-12-13)

Plan and audit of MAP.md: `MAP_IMPLEMENTATION_PLAN.md`. Owner's choices: build A+B first; routing stays an estimate for now (no paid service).
- **Already existed, not rebuilt:** many places per business with a main place and dispatch point (My places); distance radius and sort by distance, price, rating in search; nearby shops; map and list views.
- **Built (`phase63_market_11_places.sql`, run after 10):** per place, the owner chooses kind (branch, warehouse, collection point), show or hide, share pin or not, a 200-character note (`market_my_places`, `market_set_place`; at most 10 shown; the main place is the shop itself). Visitors see published places through `market_shop_places` (label, kind, town, county, note; pin rounded to about 110 m and distance only where shared; no address words, no tenant id; hidden when the shop is hidden or the place is switched off or deleted). Shoppers' private saved places (`market_my_saved_places`, `market_save_place`, `market_delete_saved_place`; max 10; one per name regardless of capitals).
- **Screens:** My Market Shop > Other places (seller); shop page Other places list and extra pins (buyer); "My saved places" and "Save the current place" in Change location (buyer).
- **Tests:** Market SQL 244 of 244 (17 new; 3 of 3 deliberate breakages caught; the tests found and fixed a real bug where switched-off places counted against the limit of 10); seller screens 8 of 8; buyer browser test 24 of 24 (real map); network screens 23 of 23 (1 timing flake in 5 runs, then stable); buyer unit tests 19 of 19.
- **Not built from the plan:** "open now" filter (opening hours are free text today; needs structured hours, a change to My Business Profile); PostGIS (step C); road routing and travel time (step D, estimate x1.3 stays); multi-shop collection route (E); transport rate tables (F, needs your agreed per-km rates); B2B network order tracking (G); consent log (H).
- **Not verified:** real Supabase; real phones; run on staging first.

### C.2h-6 PostGIS (MAP.md step C, 2026-12-13)

- **What it does:** searches by distance (`market_search` with a radius, `market_nearby_sellers`) first cut the shops with `_mkt_near_tenants` instead of measuring every shop. `0002` now carries a box-on-latitude/longitude version (works everywhere, indexed). `0012_market_postgis.sql` enables PostGIS (schema `extensions`), adds a stored point `geog` per shop kept by a trigger, a spatial (GiST) index, and switches the first cut to `ST_DWithin`. The exact distance test, the 0.5 km rounding and every privacy rule are unchanged: shoppers see no difference except speed at large size.
- **Safe without PostGIS:** if the extension cannot be enabled, 0012 prints a notice and changes nothing; searches keep the box version (tested: 250 of 250 checks with PostGIS disabled, 253 of 253 with it).
- **Bug fixed on the way:** the nearby-shops list used to cut to the limit before sorting, so with more shops than the limit it could miss the nearest; it now sorts first.
- **Tests:** Market SQL 253 of 253. New: neither method ever drops a shop that is really within the distance (7 points and radii against 60 spread-out shops), the first cut is much smaller than "everything", nearby equals the exact within-distance set, nearest-first with a limit, stored point correct, moving a shop moves the point, no pin means no point, the spatial index can be used, helpers closed to API roles. Deliberate breakages caught: PostGIS circle too small, trigger only on insert, no sort before limit, box too narrow.
- **What to do:** on staging, back up, re-run `phase63_market_02` then `phase63_market_12` (or enable PostGIS in Dashboard > Database > Extensions first). Production later, only after staging is checked.
- **Not verified:** real Supabase (extension schema, permissions); speed at large size (tested for correctness on 63 shops, not for speed at millions); distances in the last 0.6 km margin rely on the existing 0.5 km rounding.

### C.2h-7 Multi-shop collection trip (MAP.md step E, 2026-12-13)

- **What it does:** with two or more shops in the basket, or two or more shops with orders to collect, "Plan my collection trip" puts the shops in the shortest order starting from the shopper's chosen place (optionally coming back), draws numbered stops and a route line, lists each leg and the total, and offers one Google Maps link for the whole trip (optional; opens the phone's maps app). Travel mode (on foot, motorbike, car) only changes the minutes.
- **How:** `lib/route.js` (pure): exact best order for up to 8 shops (every order tried), nearest-neighbour plus 2-opt above that; uses only the pins shops chose to share (about 110 m); shops without a pin are listed with "ask them for directions", never guessed. **Frontend only, no database change** (it reuses the shop pins the market already publishes).
- **Honest labels:** distances are straight lines; road distance is an estimate (x1.3); minutes come from an assumed average speed and are shown as "Not a guaranteed time". Real road routing is still step D.
- **Tests:** route logic 8 of 8 (known distance, optimal against every other order for 6 shops, round trip, 14 shops fast, missing pins skipped, minutes by mode, link format); buyer browser test 30 of 30 (real map: planner offered, numbered stops match the list, labels, link, route line has my place plus every stop, "come back" adds the way home); buyer unit 27 of 27; seller screens 8 of 8; network screens 23 of 23.
- **Not built / not verified:** the plan is not saved with the orders; stop opening hours are not considered ("open now" needs structured hours); real phones; no live traffic.


### C.2h-8 Location sharing log, clean-up and scale test (MAP.md step H, 2026-12-13)
**Built (SQL 0013, scratch DB only, not applied anywhere):** a log of when live location sharing STARTED, was STOPPED by the sender, or ENDED with the order (or was PURGED). It holds the role and the time only, never a position, and no foreign key, so it outlives the live data. Sharing still only starts when the shop or transporter taps "Share my location". The shopper, the shop and the assigned transporter of THAT order can read it (`market_location_log`); nobody else can; API roles cannot touch the table. `market_purge_location_data(live_hours=24, log_days=180)` removes old live points and old log lines (floors: 1 hour, 30 days). It is NOT callable from the app and does NOT run by itself: schedule it (Supabase pg_cron, daily) or run it by hand. Buyer site: Orders map has "When was the location shared?" (times only).
**Tested (scratch DB):** SQL suite 263/263 (253 before + 10 new); 4 deliberate breakages were caught (wrong stop reason, anyone can read the log, no retention floor, wrong role can read) after two weak checks were strengthened. Browser check for the panel passes.
**Scale test (`integration/tests/scale.sh`, scratch DB, shops spread uniformly over Kenya, no listings on the added shops):** with 50,000 shops: first cut 0.15-1.6 ms, map area 0.8 ms, nearby 5 km 1.4 ms, market search with 10 km filter 3.0 ms; without PostGIS (box) the same order of speed (0.15-1.4 ms; search 3.1 ms); with 200,000 shops: 0.4-6.6 ms, search 3.2 ms (all averages of 20 calls on this test machine).
**NOT verified:** real Supabase (extension permissions, pooler, real hardware); real city density (shops cluster, so a 2 km circle in Nairobi holds far more than in this uniform test); many shops WITH many listings; many people tracking at once; the schedule for the clean-up (you must set it); the Kiswahili for the new texts; the seller and transporter screens do not show the log yet.

## C.3 Deviations from the blueprint (deliberate; keep unless the owner says otherwise)

| # | Blueprint | What was built | Why |
|---|---|---|---|
| 1 | 4.3: non-GTIN barcodes "stored but never auto-link" | Only valid GTINs are stored in `network_product_barcodes`; an internal label is kept only in the review item payload (`barcode_label_not_gtin`) | A unique index on labels would make two shops' private labels collide (A.7.3-K) |
| 2 | 4.2: `net_content_unit_id` | `net_content_unit text` referencing `network_units(code)` | Simpler; the code is already the key |
| 3 | 4.4 aliases; 4.7 merge/unmerge; 4.9 buyer map; `network_product_merges` | Not built | Need the admin identity (Phase 3A) or Phase 6 |
| 4 | 7.5: `network_admin_*` catalogue functions | **Now built in phase57** (`network_admin_catalogue_queue`, `_approve`, `_reject`); the phase55 helpers stay revoked | Resolved. Merge and aliases (row 3) are still not built |
| 5 | 7.11 puts server-side search filters in phase56 | They are in phase55 | The client-side filters were an existing bug |
| 6 | 4.5: `units_per_sell_unit` on the offer | **Now built in phase56** (`units_per_sell_unit`, default 1, set through `network_set_offer_terms`); `price_per_base` uses it. The old "one sell unit = one pack" assumption is gone | Resolved |
| 7 | 4.6: image-hash and nightly duplicate scan | Only the synchronous checks | Nightly job needs a scheduler decision |
| 8 | Hidden stock | The "in stock" filter excludes only suppliers who chose to show stock and are out | Otherwise the filter would reveal hidden stock |
| 9 | Unlinking | `network_publish_offer` never removes a link (NULL keeps it); removal is `network_link_offer_product(offer, NULL)` | An edit must not silently unlink |
| 10 | Brand creation | A new brand is created only when the product itself is created | A refused proposal must leave nothing behind |
| 11 | Plan: add `sell_unit_id` to offers | **Not built.** No label column | The unit label already comes from the seller's own product unit; only the pack count matters for comparison |
| 12 | Plan: "no overlapping validity for the same `min_qty`" | Stricter: one break per `min_qty` (UNIQUE and strictly increasing), so overlap cannot happen; the same quantity cannot appear twice with different seasons | Simplest rule that is always monotonic. Seasonal ladders need one more design decision |
| 13 | Plan: tier rules | Added: every break must be at or below the normal price, and breaks are refused on request-price offers (publish also refuses switching to request-price while breaks exist) | A break above the normal price would make a bigger order dearer; a request-price offer has nothing to discount |
| 14 | phase36: a contract price replaced the public price | **Behaviour change:** the buyer pays the lower of contract and public (tier) price, never more than the public one | Stated rule FR-QD-3. A contract price above the public price used to be charged |
| 15 | Offer ends / not started | Such offers stay **listed** in search and compare with `can_order = false` and `offer_state` (`EXPIRED` / `NOT_STARTED`); "only ones I can order now" hides them; submit refuses with `P0411` | Brand, supplier and category counts stay consistent (those count functions were not touched) |
| 16 | New offer fields in publish | Multiples, dates, delivery terms and pack count are set by the separate `network_set_offer_terms` (every argument replaces); `network_publish_offer` only gained `p_price_breaks` | Keeps the publish signature stable and old callers from clearing terms |
| 17 | Search with a quantity below the smallest order | Priced at the smallest order and flagged `below_min`; compare, as specified, shows `BELOW_MIN` with the number needed and no total | A list must still show a price; a comparison must not pretend |
| 18 | Not in plan | `network_quote_offer(offer, quantity)` added | `OrderSheet` computed its own estimate, which a tier would have made wrong; the browser must compute nothing |
| 19 | Plan: `phase56_stubs.sql` | Not created | Nothing extra to stub; the run reuses the phase35, 36 and 55 stubs |
| 20 | Plan: marginal tiers changeable in one place | Almost: `_net_price_for` holds the rule, but `network_confirm_order` multiplies the stored `unit_price` by the confirmed quantity, so marginal tiers would also need that line changed | Honest scope of D8 |
| 21 | 7.x Phase 3A table: `network_settings` "key/value with history" | No history table. History is the audit log (before and after). Only known keys can be set (today `verification.validity_days`) | One place for change history; an unknown key cannot be invented by mistake |
| 22 | Audit columns `before`, `after` | `before_value`, `after_value`, plus `reason` | Avoids keyword-like column names |
| 23 | `verification_status` values | Stored: `NOT_VERIFIED`, `PENDING`, `VERIFIED`, `REJECTED`. `EXPIRED` is **computed** at read from the new column `verification_expires_at` | No scheduled job needed; an expired badge disappears on time |
| 24 | 5.3 locations | Added `is_active` (soft remove), a limit of 20 per business, a lock so two phones cannot create two main places; the pin is required but valid anywhere on earth, not only Kenya (D5 default) | Later quotes can keep pointing at a removed place; cross-border businesses are possible |
| 25 | `participation_status` (ACTIVE, SUSPENDED, LEFT) | The column exists; **nothing sets it and nothing reads it.** No suspend or reinstate function | A suspend button that does not stop offers and orders would give false comfort; it needs search and ordering changes (later phase) |
| 26 | 7.10: verification documents in private buckets | Not built. The documents list holds references (a file name or link) | Needs a storage decision and policies |
| 27 | 7.7 administrator sign-in | Option A: an ordinary Supabase user, no two-person rule for settings or verification | Simplest; the owner may want two-person approval later |
| 28 | Roles LOGISTICS, FINANCE | Exist and can sign in and read settings; own no action yet | Reserved for phase59 onward |
| 29 | Verified badge in search results and offers | Not shown there. A buyer reads it with `network_supplier_profile` only | Search functions were not touched this phase |
| 30 | `contact_visibility` | Only the phone number (from `pos_tenants.phone`); no email | The business email column is unverified (A.7.3) |
| 31 | `trade_roles`, `business_types` lists | Trade roles `BUYER`, `SUPPLIER`, `CARRIER`; business types are free labels (up to 8) | Blueprint gave no list; first draft for the owner |
| 32 | Opening hours | The form stores one line of text as `{"text": "..."}`; the column accepts any object | Simplest form; a weekly grid can follow |
| 33 | Sections 8 to 14 and D1 to D17 | Not supplied. Defaults: round trip with return factor as the policy says (no default row is created: an administrator must set one), 30-minute quotes, at most 3 vehicles, collection allowed unless the seller says no, no estimates, 1,500 km limit | Owner to confirm or change through `network_admin_save_policy`, no code change |
| 34 | One policy "in force" cannot be edited | Corrections are made by scheduling a new policy for a later date (today is also in force) | Keeps old quotes explainable. A same-day mistake costs one day |
| 35 | Quote shows distance in km | Shown to 0.1 km | Needed for trust; a buyer could use repeated quotes to find a supplier's rough area (gap below) |
| 36 | Supplier's dispatch place | The main place if it sends goods, otherwise the oldest dispatch place; no choice per offer | Simplest; per-offer choice can follow |
| 37 | Per-unit weight on the shared product and on the offer | Offer value wins; both optional; a missing value gives `LOAD_UNKNOWN` | Never guess a weight |
| 38 | Adjustment conditions | Only `REMOTE_AREA` (county or town list), `HEAVY_LOAD`, `BULKY_LOAD` (share of vehicle capacity). `OFF_HOURS`, `WAITING_TIME`, `TOLL_OR_FERRY` are refused when saved | Cannot be priced without more data |
| 39 | Free delivery | Per supplier, one amount, the supplier bears the whole delivery; buyer sees "supplier pays" | Blueprint example E |
| 40 | Business-side permissions for quotes | `purchases.create` or `inventory.view` to quote; `settings.manage` to change delivery choices; `products.manage` for offer weight | Existing keys only |
| 41 | Blueprint 5.12 item 3 says a delivery order REQUIRES a stored quote | A quote is optional; an order without one works as before | Forcing it needs the owner's decision and a working distance source. Until then, a buyer could skip the platform price by sending no quote (the app does not, the database allows it) |
| 42 | One function `network_submit_order` with a quote argument | A second function `network_submit_order_quoted`, and the old one kept | Keeps the old signature, its grants and the earlier suites untouched |
| 43 | Blueprint `phase60` = baskets + checkout + shipments | Only the quote on the order | Baskets and shipments are not built (C.5) |
| 44 | Delivery quotes on collection | Collection orders never take a quote and have no delivery fee | Quotes are stored only for delivery |
| 45 | Blueprint 6.5 shipment statuses | Four only: DISPATCHED, IN_TRANSIT, ARRIVED, OUT_FOR_DELIVERY. No DELIVERED | DELIVERED was added in phase62 and only the buyer's receipt sets it. No receipt function existed before phase62 (the quantity column and statuses were never used) |
| 46 | One shipment per dispatch | A supplier adds trips by hand after marking as sent (up to 10); a trip cannot be edited, add another | Keeps the dispatch function untouched; edits need the owner's rules |
| 47 | Driver details private | The buyer of that order sees driver name and phone | Needed to receive goods; owner to confirm |
| 48 | Trips for collection orders | Refused (22023) | Nothing is transported by the platform |
| 49 | A vehicle taken from the quote | Vehicle is typed text (registration), not linked to the quoted vehicle category | Quote vehicle is a category, not a real truck |
| 50 | Blueprint 6.9 partial receiving may create stock and purchase records | Receipt records quantities only; no stock-in, purchase order, invoice or payment | Belongs to the ERP integration phase; needs the owner's choices on costing and accounts |
| 51 | Several receipts for one order | Allowed (per line, any number of times) up to what was sent | Mirrors partial dispatch |
| 52 | Closing a dispute | Buyer only, by note; no platform mediation, refund or credit note | Simplest safe rule; owner to decide if the supplier or staff may close |
| 53 | Proof of delivery | The buyer's word; no code, photo or signature | Not requested; a delivery code needs a change to trip creation |
| 54 | A part-received order | The supplier cannot "send more" while status is PARTIALLY_RECEIVED (phase36 rule, unchanged) | The buyer receives the rest or closes the problem first |

New product statuses: every proposed product starts `PENDING_REVIEW` under both D2 options. Option A (default) lets sellers link and sell it at once; Option B (change `_net_catalogue_requires_approval()` to return `true`) allows only `ACTIVE` products to be linked and shown.

## C.4 Known gaps and things NOT verified

- Nothing has run on a real database. Whether phase28, phase35 and phase36 are deployed is still unknown (D1, A.7.3-M). Run `schema/diagnostics/network_precheck.sql` first. Phases 56 and 57 have only run on scratch Postgres 16 with stand-in stubs.
- The UI suite is jsdom: it proves the screens call the right functions and show the right words. It does **not** prove how the new quantity box, discount editor and compare grid look or behave on a real phone. No browser or device test was done.
- The 3 race checks in `phase36_run.sh` were not re-run against a phase55 or phase56 database. Concurrent price-break edits during an order were not tested.
- **Confirm keeps the stored price.** `network_confirm_order` lets the supplier change a line quantity; the price stays the one stored when the order was placed, so a changed quantity does not move to another tier. Decide whether it should re-price (D8 follow-up).
- **Delivery fee on collection in the estimate.** Search and compare `est_total*` always add the delivery fee (as before); the order total drops it for collection. Logistics (Phase 4) should settle this; it was not changed.
- `PublishSheet` saves in two calls (publish, then terms). If the second fails, the offer is published and the sheet shows the error. Changing the smallest order and the multiple together can be refused by the first call (it checks against the stored multiple); change them one at a time.
- Per-break start and end dates are supported by the server and preserved on edit, but the form has no inputs for them.
- There is no screen for price history yet (service function `priceHistory` only). `MyOffersPage`, `MySuppliersPage`, `NetworkOrdersPage` and `OrderDetail` were not changed; `MyOffersPage` does not summarise breaks. Brand and pack information is still missing in `OrderDetail` and the offers list.
- `network_unlinked_offers` relies on `lb_products.barcode` and `lb_product_barcodes`; their real column list is unverified on a live database (A.7.3-H).
- Seed categories are a first draft; the owner should confirm real Kenyan retail categories.
- **Phase 3A, not verified on a real database:** (a) `is_pos_session()` is the phase27 function that reads the `pos_staff_id` claim; phase57 relies on a normal Umova sign-in having none and a business session having one. This was only exercised against a stand-in. (b) The staff checks read `pos_staff.auth_user_id` and `pos_staff.pos_tenant_id`, taken from `phase1_tenant_business_link.sql`; the live columns were not seen. (c) `auth.uid()` and `auth.users` are Supabase's. The new precheck section 8 reports all of this; run it first. (d) Tables are shown locked by privilege checks and by switching to the `authenticated` role in a scratch database, not through the real PostgREST.
- **No administrator screen and no administrator client.** The POS app's client carries business sessions, which `_net_admin` refuses by design. An administrator tool needs its own sign-in with a normal Supabase user. The first SUPER administrator must be inserted by hand (statement in the file header). Until a screen exists, staff call the `network_admin_*` functions from the SQL editor or a small tool.
- **No way to revoke a verification or suspend a business** (rows 25 and above): once approved, a business stays verified until it expires. There is also no administrator function to edit or hide a business's profile text or logo.
- **Pin entry has no map.** The form takes typed latitude and longitude, or "Use my location" (the phone's GPS). The GPS button was never tried on a real phone; in jsdom it only shows the "cannot share location" message. A map picker is the blueprint's recommended entry (D5) and is not built.
- **Verification documents are not uploaded or stored** (row 26). An administrator sees only the file names or links the business typed; the files themselves must be reachable some other way.
- **Nothing reads the new data yet.** Places and the profile are not used by search, quotes or delivery; the verified badge is not on offers (row 29). Phase59 will be the first reader of places, so its design should reference place ids.
- **Not tested:** two phones saving places at the same instant (a lock is in place but no race test was run); a very large audit log (only indexes were added); the screen on a real phone.
- The deliberate-breakage check (C.2c) covered six safeguards only.
- **The uploaded copy of this document ends at Section 7.11.** Sections 8 to 14 (including D1 to D17) are missing. D8 was taken at its stated default (whole-quantity tiers, lower of contract and tier). The owner should re-supply Sections 8 to 14, or decisions stay at defaults.

- **Phase 4 not verified on a real database.** Not run against real Supabase. The scratch database has stand-ins for `auth.uid()`, `is_pos_session()` and `pos_staff`, and no `service_role` role (the grants to `service_role` are skipped when it is absent: check on Supabase that the two service functions are callable only by it). Run `schema/diagnostics/network_precheck.sql` first; it was not extended for phase59.
- **No road-distance provider and no Edge Function.** Today a distance exists only if an administrator typed it (`network_admin_set_distance`) or the policy allows estimates. Until the Edge Function exists, most delivery quotes will say `DISTANCE_UNAVAILABLE`. The two service-role functions are ready for it. Provider choice, cost and terms are an owner decision.
- **No administrator screen.** Rates, vehicles, policies and adjustments can only be set by calling the functions from a signed-in administrator session.
- **Quotes are not tied to orders yet.** `network_submit_order` ignores them; a buyer's order still uses the old flat delivery fee and the order total is unchanged (C.5).
- **Nothing computes what a supplier bears for reporting.** The amount is kept privately in the quote snapshot only.
- **A buyer can learn roughly where a supplier sends from** by asking for quotes to many pins: each answer shows distance to 0.1 km. Limited by 200 quotes a day and by the 3-decimal key (about 110 m); not eliminated.
- **No regions, taxes or levies, no multi-stop or consolidated shipments (4B), no per-seller allowed vehicles, no waiting or toll charges.** Centrally set rates may need legal review before go-live (5.13 / D18); this was not done and is not code.
- **Not tested:** two buyers asking the same question at the same instant (the daily count and dedupe are not locked); a rate or policy changing during a quote; the new screens on a real phone; large numbers of cache rows (there is no clean-up of expired distances).
- **Weight and size are optional and mostly empty.** Every item needs a weight and volume before it can be delivered; the shared catalogue has none. Someone must fill them in (a seller per offer, or staff per product).
- The two new UI screens are tested in jsdom only (what they call and say), not on a phone.

- **Phase 5 not verified on a real database** (same stand-ins as C.4 above). Do not re-run phase36, phase55 or phase56 after phase60, phase61 or phase62: they would put back the older `network_submit_order` body that ignores quotes.
- **A quote is not forced** (deviation 41). A buyer who sends no quote still pays the supplier's flat fee.
- **Supplier confirmation does not recompute delivery.** If a supplier lowers a quantity when confirming, goods change but the quoted delivery charge stays. The free-delivery limit is not re-checked either.
- **The search and compare estimates still add the supplier's flat fee**, also for collection (phase56 behaviour, unchanged); only the order sheet shows the platform price.
- **`network_order_delivery_view` has no screen** (neither the buyer's order page nor the supplier's).
- **Not tested:** two orders using one quote at the same instant (the unique index would stop the second, with a database error, not the P0414 sentence); the order sheet on a phone; a buyer with several saved places (the sheet always uses the first, the default one: there is no place chooser).
- **The delivery address text is still free typing**, separate from the saved place used for the price. A buyer can price one place and type another address.

- **Phase 6 not verified on a real database** (same stand-ins as C.4 above).
- **Correction (2026-12-10):** the line that stood here said the buyer's existing receipt closes the order. That was wrong: no receipt function existed until phase62 (C.2g). Phase 6 alone left orders in "sent" for ever.
- **No GPS, no consolidated shipments, no photos** (Phase 6).
- **Phase 7 not verified on a real database** (same stand-ins as above). Receipt changes no stock and posts no purchase or sale: after "Received" the buyer's stock and books are unchanged, and the supplier's stock was never reduced by dispatch either (reservations only).
- **No evidence upload, no staff mediation, no refund or credit note, no notifications** when a message arrives or a problem closes.
- **A short delivery has no special path:** the buyer receives what came, reports a problem for the rest, and closes it when settled; the order may stay PARTIALLY_RECEIVED until then.
- **Not tested:** two people receiving the same order at the same instant (the order row is locked but no race test was run); the screens on a real phone.
- **A trip's details cannot be corrected**, and a milestone cannot be undone. A wrong status needs a new trip and a note.
- **Supplier confirmation still does not recompute delivery**, and no place chooser exists in the order sheet (both carried from Phase 5). The delivery address stays free text.
- **Buyers are not notified** when a trip moves; they see it when they open the order.
- **Not tested:** two phones moving the same trip at once (the row is locked but no race test was run); the screens on a real phone; the call link on a real phone.
- The delivery breakdown screen swallows errors silently: an order without a quote shows nothing, and so does a failed load.

## C.5 NEXT STEP FOR THE AI: Phase 8 (`phase63`), ERP integration

**Do not start without the owner's go-ahead.** Ask again for Sections 8 to 14 (D1 to D17). Still unanswered: baskets now or later (default: later); force a quote on delivery orders (default: optional); driver name and phone visible to the buyer (default: yes); delivery code as proof of delivery (default: no); who may close a dispute (default: buyer). D18 (legal review of centrally set transport rates) gates go-live of Phases 4 and 5, not building.

**Starting point.** Read C.2g and blueprint 6.6 and Section 7 (ERP links). Today dispatch only reserves, receipt only counts, and `network_orders.buyer_record_id` and `supplier_record_id` (phase36) are unused. Nothing touches stock, purchases, sales, invoices or payments.

**Build (propose, confirm with the owner, then build).** (1) Supplier side: on dispatch, create or link the sale or invoice record and take the stock out (consume the reservation); (2) buyer side: on receipt, create the purchase record and put the received quantities into stock, mapping the shared product to the buyer's own product (offer a "create my product" path); (3) invoice and payment status shown on the order (still separate from delivery); (4) all of it inside the existing ledger-safe functions or new wrappers, never trusting the client for prices; (5) fix the gaps that fit (confirm re-prices delivery, place chooser, notifications); (6) update Part C. **The owner must decide costing, account mapping and whether the buyer's stock-in is automatic or a button before any posting code is written**: this touches books of two businesses and is the riskiest phase so far.

**Before you write anything.** Stand up the scratch database (below) and run `schema/tests/phase62_run.sh`: it must print 97/97, 103/103, 155/155, 125/125, 105/105, 41/41, 40/40, then phase62 54/54 and the upgrade check, before you change anything.

**Rules that apply to all work (do not break these)**
- Additive and re-runnable migrations. Tenant comes only from `_net_me()`; permissions via `pos_require` with existing keys. Money and stock actions that can be retried use the phase35 ledger.
- Never expose seller SKU, cost, selling price, exact stock, contract prices of other buyers, a business's coordinates or address words, rates, or what a supplier bears (to the buyer).
- Never apply anything to a real database. Say plainly what was not verified.
- Finish by updating this Part C (progress table, deviations, gaps) and re-delivering the whole file.

**How to run the scratch tests (Postgres 16 binaries are in `/usr/lib/postgresql/16/bin`)**
```
export PATH=/usr/lib/postgresql/16/bin:$PATH
D=/var/tmp/pgnet; mkdir -p $D; chown postgres:postgres $D; chmod 700 $D
su postgres -c "initdb -D $D/data -A trust"
su postgres -c "/usr/lib/postgresql/16/bin/pg_ctl -D $D/data -o '-p 5536 -k $D' -l $D/log -w start"   # use the full path inside su; PATH is not inherited
cd pos-erp/schema/tests && sh phase62_run.sh         # expect: 97, 103, 155, 125, 105, 41, 40 on a phase62 database, then phase62 54/54 and the upgrade check
node --test pos-erp/tests/network_helpers.test.mjs    # expect: 20 pass
# screen tests (paths inside are hard-coded to /home/claude/proj/pos-erp and /home/claude/uitest: symlink them to your copy)
cd pos-erp/tests/network-ui && npm i && sh setup_db.sh && node build.mjs ui.test.jsx dist/ui.test.mjs && node --import ./harness/dom.js --test dist/ui.test.mjs   # expect 23 pass; run setup_db.sh again before every re-run (the tests change the data)
```
Defaults used by the scripts: `PGHOST=/var/tmp/pgnet PGPORT=5536 PGUSER=postgres`. `phase61_run.sh`, `phase60_run.sh`, `phase59_run.sh`, `phase57_run.sh` and `phase56_run.sh` still work for the earlier phases (each stops at its own phase).

---

# PART A: PRESERVED AUDIT AND VERIFICATION ADDENDUM

> A.1 to A.6 below are the original audit text, unchanged except that heading levels were demoted so they nest under Part A. Section numbers inside A.1 to A.6 (for example "§5") refer to the **original development instructions**, which were not in the uploaded materials (see A.7, item C5). They are not the section numbers of this blueprint.

### Umova My Business: Supply Chain Network Expansion
#### Phase 1: Audit of the existing network, gaps, and plan

Scope: read-only audit of `pos-erp.zip` against the 14 sections of the development instructions. No code or migrations were changed.
Files read in full: `services/networkService.js`, `utils/networkHelpers.js`, `schema/phase36_network.sql`, `NetworkWorkspace`, `FindStockPage`, `NetworkOrdersPage`, `CompareSheet`, `OrderSheet`, and the write paths in `purchaseService.js`, `inventoryService.js`, `saleService.js` and `phase35_offline_idempotency.sql`.
Run: `node --test tests/network_helpers.test.mjs` gives 8 of 8 passing. The SQL scenario suite (98 checks) and UI suite (13) need a local Postgres and were not run.
Not yet read, to be read at the start of Phase 2: `OfferSheet`, `PublishSheet`, `OrderDetail` (skimmed only), `MyOffersPage`, `MySuppliersPage`, `productResolverService.js`, `barcodeService.js`, `phase28_permissions.sql` in full, and the `lb_products` column list.

---

#### 1. What exists today (and is good: keep it)

**Architecture is sound and should be the base.**
- 7 locked tables (`network_offers`, `network_offer_buyer_prices`, `network_connections`, `network_orders`, `network_order_lines`, `network_reservations`, `network_order_events`): RLS on, no policies, no grants. Everything goes through `SECURITY DEFINER` functions.
- Tenant comes from `get_current_tenant_id()`; the browser never supplies a tenant id.
- Permissions are checked in the database with `pos_require`, reusing existing keys (no new permission keys).
- Idempotency via the phase35 ledger (`_pos_claim_op` / `_pos_finish_op`) on submit, confirm and dispatch; the same reference with a different request is refused (P0409).
- Prices are decided on the server. The browser's `expectedTotal` is only a check (P0410 if it differs).
- Privacy of sellers: search returns only approved fields. Cost, selling price, SKU, exact stock and customers are not exposed. Stock is shown as bands (In stock / Low / Out).
- Stock reservation on confirm locks the inventory row `FOR UPDATE`, so two simultaneous confirmations cannot over-reserve.
- Invoice status and payment status are separate columns from fulfilment status, and nothing in phase36 changes them.
- Dispatch does not mark anything paid or received.
- Compare shows best-per-row marks and no single overall winner.
- Offers are visible to all approved businesses, not only connections (`accept_new_buyers` controls whether strangers may order).
- Offline behaviour: network screens say plainly when internet is needed and keep what is already on screen.
- UI: card kit, green/gold identity, mobile-first, `Notice` for errors in plain language (`mapNetworkError`).

#### 2. Gap matrix against the instructions

Legend: DONE = meets the section; PART = partly; NONE = absent.

| § | Requirement | State | What exists / what is missing |
|---|---|---|---|
| 3 | Shared catalogue, standard product identity | **NONE** | Offers are one row per `(tenant_id, product_id)` pointing at the seller's private `lb_products`. There is no shared product record. "Same product across sellers" is only a free-text name match. |
| 3 | Brand, packaging size, description, SKU, images | **PART** | Name, category, unit, `image_url` returned. No brand, pack size or description in the offer output. SKU is deliberately hidden today (it is seller-private); the shared identity must use a network code or barcode instead. |
| 3 | Quantity discounts, price validity, delivery terms | **NONE** | Single `network_price`, one `min_order_qty`. Delivery is `delivery_areas[]`, `delivery_days`, `delivery_fee` only. |
| 3 | Pause / update / remove | **DONE** | `network_set_offer_status`, republish via upsert. |
| 3 | Privacy of cost, margin, exact stock | **DONE** | Verified in `network_search_offers` and `network_my_offers`. |
| 4 | Search by name, brand, barcode, category | **PART** | Name, supplier name, category, and exact barcode (through the same text box). No brand field. |
| 4 | Filter by supplier, location, availability | **PART** | Category only on the server. "Hide out of stock" and "orderable only" filter on the phone after paging, so a page of 30 can show fewer than 30 and hide matches on later pages. No supplier or location filter. |
| 4 | Sort: price, landed cost, delivery, MOQ, distance | **PART** | price, delivery, moq, A to Z exist. No landed-cost or distance sort. |
| 4 | Ratings (verified) | **NONE** | |
| 4 | Order from results | **DONE** | Single-line order from an offer. |
| 5 | Logistics pricing engine | **NONE** | No vehicle tables, no rates, no distance, no coordinates on tenants, no admin screen. |
| 5 | Delivery charge today | **Conflicts** | `delivery_fee` is set by each supplier per offer, and the order uses `greatest()` of line fees (not a sum, not distance based). This is exactly the "distributor sets own rate" behaviour §5 forbids, so it has to be superseded, not extended. |
| 6 | Total landed cost | **PART** | `est_total_at_min = price × MOQ + delivery_fee`. It is computed at minimum quantity only, ignores the quantity the buyer actually wants, ignores quantity discounts, and has no "additional charges" line. Compare compares this one number. |
| 7 | 11 milestones | **PART** | 8 statuses exist. Missing as states: in transit, arrived, out for final delivery, delivered, completed. `REJECTED` is stored as `CANCELLED` with `cancelled_by='SUPPLIER'`. |
| 7 | Partial approve / dispatch / receive | **PART** | Partial confirm and partial dispatch work at line level. `PARTIALLY_RECEIVED` is allowed by the CHECK constraint but no function can ever set it. |
| 7 | Receiving, quantities received, damaged/missing/wrong | **NONE** | `qty_received` column exists; there is no receive function and no receive screen. Dispute is a one-way status flip with a free-text reason. DISPUTED has no resolution or exit. |
| 7 | Proof of dispatch / delivery, documents | **NONE** | No document or photo table. |
| 7 | Event history that cannot be silently overwritten | **PART** | Events are append-only by convention only. No trigger blocks UPDATE/DELETE on `network_order_events`; events have no notes field; the buyer's view only returns `detail` for REJECTED/CANCELLED/DISPUTED. |
| 7 | Payment/invoice separate from shipment | **DONE (structure)** | Columns exist and stay untouched. Nothing sets them yet. |
| 8 | Buyer, seller or both on one account | **PART** | A tenant can already publish and buy, gated by permissions. There is no business profile (type: manufacturer / distributor / wholesaler / retailer, location, verified flag). |
| 8 | Supplier portal: customers, balances, reports | **NONE** | Order list only. |
| 8 | Multi-supplier basket | **NONE** | One order = one supplier (enforced). Consolidated delivery needs a shipment concept above order. |
| 9 | Buyer side: purchase record, stock-in, payable | **NONE** | Phase 6 per phase36 header. `buyer_record_id` / `supplier_record_id` / `buyer_product_id` columns are reserved. |
| 9 | Supplier side: sale, stock-out, receivable | **NONE** | Same. Reservations are never set to `CONSUMED`. |
| 9 | Atomic, server-side stock changes | **See finding A** | |
| 10 | Subscriptions, fees, promotions | **NONE** | No tables. |
| 11 | Admin controls and audit | **NONE** | Only `pos_tenants.status = 'approved'` acts as verification. No platform-admin role was found in the code searched. Supplier-side audit rows are written to `pos_audit_log` for network actions (good). |
| 12 | UI consistency | **DONE** | Reuse `CardKit`, `Sheet`, `networkKit`. |
| 13 | Security base | **DONE** | See section 1. |

#### 3. Key findings that change the plan

**A. The existing purchase, receiving and sales write paths are not atomic server-side.**
`goodsReceivedService`, `applyStockMovement` and `saleService.create` run as several separate table calls from the phone: read stock, then write stock, then insert the movement; `saleService` inserts header, items and payments in sequence and tries to undo from the client if a step fails. Only `pos_apply_stock_adjustment` (phase35) is a real server-side atomic function (advisory lock, idempotency ledger, movement row).
Section 9 and §13 say "use the existing stock movement service" *and* "secure, atomic server-side operations". These cannot both be met by simply calling the client services from the network code. Proposed resolution: build network-specific server functions that perform the same writes in one transaction, using the same tables, movement types, average-cost rule, numbering and `post_grn_to_supplier_balance`, so the data looks identical to a normal GRN/sale and the existing screens, reports and ledgers keep working. Before Phase 6 I must read the sale/GRN triggers (for example the salon commission trigger on `lb_sale_items`) so the server path does not skip or double any of them. I have not yet verified where sale stock is decremented (client or trigger).

**B. Nothing exists for geography.** I found no latitude/longitude, county or town column on tenants, no distance provider and no vehicle or rate tables. Sections 4 (distance sort/filter) and 5 (verified road distance) depend on this. It needs a decision on how a business sets its location and which road-distance source is used.

**C. Delivery pricing conflicts with the current model** (see matrix). Phase 4 should deprecate `network_offers.delivery_fee` for network pricing rather than keep two sources of truth. Existing orders keep their stored fee as history.

**D. Statuses are a CHECK constraint on `network_orders.status`.** Extending to 11 milestones is a safe, additive change, but several functions and `STATUS`/`progressFor` in `networkHelpers.js` assume the 8 values and a 5-step bar. Partial states are better modelled as quantities per line (already present) plus a derived label, not as extra statuses.

**E. Platform administration has no home yet.** Admin features (verification, categories, rates, fees, disputes, promotions) need an identity that is not a normal tenant. I have not found one in the code searched. It must be added without weakening tenant isolation: a separate admin role claim, functions that check it, and every change written to an audit table.

**F. Smaller issues seen in the current code**
- Client-side filters after pagination (see §4 row) can mislead.
- Search matches with `position()` over lowercased text, with no supporting index; fine for a small network, will slow as offers grow.
- `delivery_fee` uses `greatest()` across lines, so a mixed order is under- or over-charged relative to any real rule.
- After dispatch the reservation stays `ACTIVE` while stock is still on hand, so "available" is understated until Phase 6 consumes it. Documented in phase36, but it must be closed in Phase 6.
- `network_get_order` shows the counterparty's business phone to both sides; acceptable, but note it for the privacy review.
- phase36 states it is written for staging and has not been run on a real database. I do not know whether it has been applied anywhere.

#### 4. Proposed phases (what I would do next, nothing run yet)

Migration numbering continues after `phase54` (so `phase55`, `phase56`, ...), each additive, re-runnable (`IF NOT EXISTS`, `CREATE OR REPLACE`) and with its own scratch-DB scenario file in `schema/tests/` following the phase36 pattern. No migration is applied to production by me.

**Phase 2: Shared catalogue and discovery** (`phase55_network_catalogue.sql`)
- New `network_products` (standard identity: barcode/GTIN, brand, name, category, pack size, unit, description, image, status) and a nullable `network_offers.network_product_id`. Offers link to it; sellers' private `lb_products` stay private.
- Matching: automatic by barcode, otherwise a seller picks an existing network product or proposes a new one; admin review comes in Phase 7/admin work.
- Offer extras: price breaks table (`network_offer_price_breaks`), `valid_from` / `valid_until`, delivery terms text, brand and pack size in output.
- `network_search_offers` gets server-side filters for brand, supplier, availability and in-stock, plus a grouped "same product, many sellers" view.
- Files: `networkService.js`, `networkHelpers.js`, `FindStockPage.jsx`, `PublishSheet.jsx`, `OfferSheet.jsx`, tests.

**Phase 3: Price comparison**
- Compare by quantity the buyer chooses, including price breaks; add MOQ and delivery-time rows already there; no overall winner.
- Move the "hide out of stock / orderable only" filters server-side.

**Phase 4: Logistics pricing and landed cost** (gated, see below)
- Tables: vehicle categories, rate-per-km with effective dates, adjustments (remote area, weight/volume), policy (one-way / round trip), all admin-managed and audited. Distance from a verified road-distance source (decision needed, finding B).
- `network_quote_delivery(...)` server function used by search, compare and order; the order stores the quote as a snapshot and the buyer sees it before confirming.
- Landed cost = product + delivery + additional charges, computed on the server and shown as separate lines; landed-cost sort.
- Multi-stop and consolidated deliveries: allocation across buyers is its own sub-design (needs a shipment table above orders).
- **Gate:** per the instructions, the pricing framework must get Kenyan competition-law and regulatory review before it goes live. I am not able to give that review; I will build the rates as configurable data so the framework can change without code changes.

**Phase 5: Tracking, proof, disputes** (`phase5x_network_tracking.sql`)
- Extend status set to the 11 milestones; add `network_order_documents` (dispatch/delivery proof) and a structured `network_order_issues` (damaged / missing / wrong, quantities, resolution).
- `network_receive_order` for the buyer (quantities received), setting `PARTIALLY_RECEIVED` / `RECEIVED` / `COMPLETED`.
- Block UPDATE and DELETE on `network_order_events` with a trigger; add actor, notes and document links.
- Add transition table validated server-side; existing function names and behaviour stay.

**Phase 6: ERP integration** (see finding A)
- Server functions that, in one transaction and idempotently, create the buyer's GRN/purchase record + stock movement + supplier payable, and the supplier's sale + stock-out + receivable, store the links in the reserved `*_record_id` columns, and set reservations to `CONSUMED`.
- Buyer product mapping (`buyer_product_id`) with a "create item from this" fallback.

**Phase 7: Commercial infrastructure**
- Subscription plans, fee schedules and recorded commercial agreements, kept separate from goods and transport amounts; fees apply only when an agreement is recorded. Consumer access stays free.
- Admin area: verification, catalogue, rates, disputes, promotions, all audited.

**Phase 8: Test, security review, production readiness**
- Scenario tests per phase, tenant-isolation and permission matrix tests, concurrency tests (as in phase36), staged migration runbook, rollback notes.

#### 5. Decisions I need from you before Phase 2

1. **Is phase36 already applied** on staging or production? If yes, the next migrations must be written against what is actually deployed (run `network_precheck.sql` and send me the output).
2. **Who curates the shared catalogue?** Option A: a seller's barcode auto-creates a network product on first publish and Umova staff clean up later. Option B: only admin-approved products can be linked. Option A is faster for small businesses; B is cleaner. My default is A with an admin merge tool.
3. **Umova admin identity:** how do Umova staff sign in today, and is there any platform-level role outside a tenant? If not, I will propose one in the Phase 7 design but will need it earlier for rates (Phase 4).
4. **Location and distance:** how should a business record its location (map pin, address, or both), and is there a preferred road-distance provider?

If I do not hear otherwise I will proceed with Phase 2 using defaults 2 (Option A) and will not apply anything to a real database.

#### 6. Outstanding / not verified
- SQL and UI test suites were not run here (no Postgres in this session); only the JS helper tests were run.
- `OfferSheet`, `PublishSheet`, `OrderDetail`, `MyOffersPage`, `MySuppliersPage` and the product resolver were skimmed or unread; conclusions about them are limited to what the service and SQL show.
- Triggers on `lb_sales`, `lb_sale_items`, `lb_goods_received*` and `lb_inventory` were not fully traced.
- The live database may differ from the stubs used in the scratch tests (the repo notes already say this).

---

## A.7 Verification addendum (re-check against source)

Purpose: the original audit left several items unread or unverified. This addendum records what was re-checked, what changed, and what is still unknown. Nothing in A.1 to A.6 was deleted; where a statement there is now corrected or answered, the correction is here.

### A.7.1 Original claims re-verified in source

| Original claim | Evidence examined | Result |
|---|---|---|
| 7 locked tables, RLS on, no policies, no grants | `schema/phase36_network.sql` (`ENABLE ROW LEVEL SECURITY` + `REVOKE ALL` loop over the 7 names) | **Confirmed** |
| Tenant from `get_current_tenant_id()`, never from the browser | `_net_me()` in phase36; `networkService.js` sends no tenant id | **Confirmed** |
| Permissions checked with `pos_require`, reusing existing keys | phase36 header and every function body; key list in `phase28_permissions.sql` `pos_all_permissions()` (24 keys, none network-specific) | **Confirmed** |
| Idempotency via `_pos_claim_op` / `_pos_finish_op` on submit, confirm, dispatch; different request on same reference gives P0409 | `phase35_offline_idempotency.sql`; phase36 `network_submit_order`, `network_confirm_order`, `network_dispatch_order` | **Confirmed.** Note: cancel, reject, preparing and dispute are not ledger-protected; they are naturally idempotent through status checks |
| Price decided on server; `expectedTotal` only a check (P0410) | `network_submit_order` | **Confirmed.** A P0410 raises inside the transaction, so the order and the claim row both roll back and the same reference can be reused |
| Seller privacy (no cost, selling price, SKU, exact stock, customers) | `network_search_offers` output object | **Confirmed.** Output also includes `supplier_tenant` (the supplier's tenant UUID) |
| Confirm reserves stock under `FOR UPDATE` on the inventory row | `network_confirm_order` | **Confirmed** (the lock is on the `lb_inventory` row; if no row exists there is nothing to lock, unlike `pos_apply_stock_adjustment` which also takes an advisory lock) |
| `delivery_fee` uses `greatest()` across lines | `network_submit_order` (`v_fee := greatest(v_fee, o.delivery_fee)`) | **Confirmed** |
| `PARTIALLY_RECEIVED` allowed by CHECK but nothing sets it | CHECK list in `network_orders`; no function writes it; `qty_received` is never written | **Confirmed** |
| `REJECTED` is stored as `CANCELLED` with `cancelled_by='SUPPLIER'` | `network_reject_order` | **Confirmed** |
| No trigger blocks UPDATE/DELETE on `network_order_events`; buyer sees `detail` only for REJECTED / CANCELLED / DISPUTED | phase36 (no trigger defined); `network_get_order` | **Confirmed** |
| Search: name, supplier name, category, exact barcode; sorts price / delivery / moq / A-Z | `network_search_offers` | **Confirmed.** Detail: the barcode match is on `lb_products.barcode` only, not on `lb_product_barcodes` (carton / pack barcodes). The `relevance` sort has no relevance ranking: it falls through to product name order |
| Client-side "hide out of stock / orderable only" filters | `pages/FindStockPage.jsx` (`shown = all.filter(...)` after paging) | **Confirmed** |
| `STATUS` and `progressFor` assume 8 statuses and a 5-step bar | `utils/networkHelpers.js` | **Confirmed** |
| JS helper tests 8 of 8 pass | `node --test tests/network_helpers.test.mjs` re-run in this session | **Confirmed (8 pass, 0 fail)** |
| No geography columns, no platform-admin identity | Repo-wide search for latitude / longitude / geocode / PostGIS / county, and for admin or superadmin roles (only `service_role` grants and the unrelated `elimu` module roles found) | **Confirmed absent** within the zip |
| Next migration number is `phase55` | `schema/` listing: highest numbered file is `phase54_salon_commission_checkout.sql` (also `phase50a`, `phase51_*` variants exist) | **Confirmed** |
| Network is not part of offline queue | `offline/` has no `network_` or `networkService` reference; outbox kinds include `sale`, `shift_open` and others, none for the network | **Confirmed** |

### A.7.2 Open items from A.6 that are now answered

| Item from A.6 / finding A | Answer |
|---|---|
| "Where sale stock is decremented (client or trigger)" | **Client.** `services/saleService.js` `create()` loops over `sale.items` and calls `applyStockMovement({ movementType: 'SALE', quantity: -item.quantity, ... })` from the browser after inserting the sale, items and payments. No stock-decrement trigger was found in the repo SQL. |
| Goods receiving path | **Client, multi-step.** `goodsReceivedService.createFromPO` / `createQuickReceipt` insert the GRN, insert `lb_grn_items`, loop `applyStockMovement(PURCHASE_RECEIPT)`, update `lb_products.cost_price`, roll up PO quantities, then call RPC `post_grn_to_supplier_balance` and optionally `supplierService.recordPayment` (RPC `record_supplier_payment`). A failure after the stock step returns a warning instead of rolling back (by design, to avoid double receipt). |
| Average-cost rule | Implemented in the browser in `applyStockMovement` (`purchaseService.js`): weighted average on receipts only (`quantity > 0 && unitCost > 0`); sales and adjustments leave `average_cost` unchanged; `stock_status` recomputed (`NORMAL` / `LOW_STOCK` / `OUT_OF_STOCK`). Any server-side replacement must reproduce this exactly. |
| Document numbering | PO, GRN, supplier return, sale and receipt numbers are **count-based and generated in the browser** (`generatePONumber`, `generateGRNNumber`, `generateSaleNumber`, `generateReceiptNumber`). The source comments themselves flag collision risk. `generate_sale_number()` (phase47) is a sequence-based function but is granted only to `service_role`. |
| Triggers on `lb_sales` / `lb_sale_items` / purchasing tables | Found in repo SQL: `trg_pos_guard_sale_discount` (BEFORE INSERT/UPDATE on `lb_sale_items`, phase28); `trg_lb_sale_item_service_hooks` (AFTER INSERT on `lb_sale_items`) and `trg_lb_sale_void_commissions` (AFTER UPDATE OF status on `lb_sales`) (phase54); `trg_lb_po_comm_delivery_history` (BEFORE UPDATE on `lb_purchase_orders`, phase50); and the permission triggers `trg_pos_perm_*` from phase28 section 8 (`lb_purchase_orders` I/U/D needs `purchases.create` or `inventory.receive`; `lb_sales` INSERT needs `sales.create`; `lb_supplier_payments` / `lb_customer_payments` need `payments.record`; `lb_products` UPDATE needs `products.manage`, `inventory.receive` or `inventory.adjust`). **These permission triggers fire inside SECURITY DEFINER functions** because they test the caller's JWT. Other triggers on tables whose DDL is not in the repo (for example `process_credit_sale_payment`, referenced by `customerService.js`) are known only by name. |
| Customer and supplier balances | `lb_customers.outstanding_balance` is moved only by RPC `record_customer_payment()` and the trigger `process_credit_sale_payment` (per `customerService.js` header; body not in repo); history in `lb_customer_credit_transactions`. `lb_suppliers.outstanding_balance` is moved by `post_grn_to_supplier_balance(p_grn_id)` and `record_supplier_payment(...)` (bodies not in repo). |

### A.7.3 New findings (continue the lettering of A.3)

**G. The till can sell stock that a network order has reserved.** `saleService.create` pre-checks `lb_inventory.quantity` only (and skips the check entirely for offline-queued sales). It never subtracts `network_reservations`. phase36's header says the reservation keeps goods from "being offered twice", which is true only within the network. A shop can still sell reserved stock at the till, leaving a confirmed network order that cannot be dispatched. Needs a policy decision (Section 14, D12) and a server-side rule in Phase 6.

**H. Base tables are not in the repo.** The `CREATE TABLE` statements for `lb_products`, `lb_inventory`, `lb_stock_movements`, `lb_purchase_orders`, `lb_purchase_order_items`, `lb_goods_received_notes`, `lb_grn_items`, `lb_suppliers`, `lb_supplier_payments`, `lb_sales`, `lb_sale_items`, `lb_customers`, `lb_warehouses`, `lb_product_units`, `lb_product_categories`, `pos_tenants` and `pos_audit_log` are **not in the zip**, and neither is `get_current_tenant_id()`. Their columns are known only from how the code and phase SQL use them (plus a few documented assumptions in phase28 and phase42 headers). Everything in Section 8 that touches these tables is therefore **[REFERENCED]**, and `network_precheck.sql` parts 2, 4, 5 and 7 must be run and read before Phase 6 is written.

**I. `pos_require` and `pos_enforce_permission` pass non-POS sessions.** By design (phase28) both return without checking when the JWT has no `pos_staff_id`. Network functions then rely on `get_current_tenant_id()` alone for such sessions. How a non-POS session obtains a tenant (the "main Umova app") is not visible in the zip. If any such session can carry a tenant claim, it bypasses per-permission checks on every network function. Must be verified on staging (Section 10, S3).

**J. Tenant versus business.** The unit of identity in the network is `pos_tenants` (one row per signed-up business). The ERP also has `lb_businesses` (a tenant can have more than one; `lb_products.business_id` is nullable per the phase42 header) and branches. phase36 ignores `business_id`: offers are per `(tenant_id, product_id)`, and stock is read from the tenant's single default warehouse (`_net_wh`). In this document, **"business account" means a `pos_tenants` row**, and a multi-branch tenant publishes one stock position (its default warehouse). Per-branch publishing is out of scope unless decided (D14).

**K. Barcodes are unique only inside one tenant and business.** `scanner_schema.sql` creates `uq_lb_products_barcode_scoped` on `(tenant_id, business_id, barcode)` for active products, and `lb_product_barcodes` (UNIT / CARTON / INNER_PACK / SUPPLIER / OTHER with `pack_quantity`) under the same scope. So two sellers can legitimately hold different private product rows with the same barcode, which is what makes barcode-based matching into a shared catalogue possible, and also means barcodes alone are not proof of identity (private internal labels such as CODE-39 are accepted by `isValidBarcode`, 3 to 48 characters; EAN-13 checksum is advisory only).

**L. Categories are free text per business.** `network_offer_categories` groups by `c.name` across tenants and `network_search_offers` filters by exact `c.name`. There is no global taxonomy, so "Cooking Oil" and "cooking oils" are different filters. A network category tree is required (Section 4).

**M. Deployment status of the prerequisites is unknown.** The headers of `phase28_permissions.sql` and `phase35_offline_idempotency.sql` also say "NOT YET RUN ANYWHERE", exactly like phase36. The audit's decision Q1 asked only about phase36. It must also cover phase28 and phase35, since phase36 stops with an error if they are absent.

### A.7.4 Contradictions and missing inputs found

| # | Contradiction or gap | Where | Handling in this blueprint |
|---|---|---|---|
| C1 | "Use the existing stock movement service" versus "atomic server-side operations" cannot both be met by calling the browser services (audit finding A, now confirmed in source) | Original instructions §9 / §13 | Section 8: server functions replicate the same writes in one transaction |
| C2 | Audit says stock reservation prevents double-offering, but the till ignores reservations (finding G) | phase36 header versus `saleService.js` | Decision D12; Section 8.7 |
| C3 | Requirement that consumers have free product and retailer discovery versus the current model: every network function needs a business session, `anon` has no EXECUTE, and the only price exposed is the B2B `network_price` | Brief versus phase36 | Section 1.5 and Section 2.3: a separate, allow-listed public read path; consumer price source is decision D6 |
| C4 | Network is an opt-in capability in navigation (`navConfig.js`: `network ... optIn: true`) but the database functions never check the opt-in | `navConfig.js` versus phase36 | The opt-in is a **display** setting only (stored in `lb_pos_settings`). Do not treat it as access control. Participation control is `network_business_profiles.participation_status` [PROPOSED] |
| C5 | The audit refers to "11 milestones" but does not list them, and the original instructions were not in the uploaded materials | Audit gap matrix §7 | Section 6 proposes a 10-step timeline plus exception states. **[OWNER]** to confirm against the original list (D3) |
| C6 | Platform admin is scheduled for Phase 7 but is needed for central rates in Phase 4 (the audit's own decision Q3 notes this) | Audit phases | Roadmap adds Phase 3A (admin identity, profiles, verification) before Phase 4 |
| C7 | The audit says "no new permission keys", but order approvals, dispute handling and profile management have no natural existing key | Audit section 1 | Section 7.6 proposes reuse for Phases 2 to 5 and a small set of new keys only for approvals (D9) |
| C8 | The audit reports the SQL scenario suite as 98 checks; a text search finds 99 `chk(` occurrences in `schema/tests/phase36_scenarios.sql` (probably 98 checks plus the helper definition) | Audit header | Not run (no Postgres here). Treat the count as unverified |
| C9 | The order-sheet client reference logic reuses one reference while the request signature is unchanged; the signature excludes `expectedTotal` | `OrderSheet.jsx`, `networkHelpers.orderSignature` | Safe today because P0410 rolls back the claim. Any future change that makes a failed submit leave a claim row would break this; add a test (Section 13) |
| C10 | `pos_client_ops` has no retention policy and is keyed per tenant | phase35 | Cross-tenant operations need one reference per acting side. Retention is decision D17 [TECH] |

### A.7.5 What remains unread or unverified after this pass

- **Read in full:** `phase36_network.sql`, `phase35_offline_idempotency.sql`, `networkService.js`, `networkHelpers.js`, `phase28_permissions.sql` (sections 1 to 8), `purchaseService.js` (PO create, GRN paths, `applyStockMovement`, numbering), `saleService.js` (`create`), `scanner_schema.sql` (sections 0 to 2), `productFields.js`, `network_precheck.sql`.
- **Read in part (targeted search only):** `OrderDetail.jsx`, `OrderSheet.jsx`, `PublishSheet.jsx`, `FindStockPage.jsx`, `NetworkWorkspace.jsx`, `productResolverService.js`, `supplierService.js`, `customerService.js`, `navConfig.js`, `POSApp.jsx` routes.
- **Not read:** `OfferSheet.jsx`, `CompareSheet.jsx`, `MyOffersPage.jsx`, `MySuppliersPage.jsx`, `NetworkOrdersPage.jsx`, `networkKit.jsx`, `barcodeService.js`, `reversalService.js`, `phase29_sale_reversals.sql` (beyond the credit-balance lines), `etims*` services, `tests/network-ui/*`.
- **Not run:** SQL scenario suite and UI suite (no Postgres). Only the JS helper tests were run.
- **Not visible in the repo:** every base table definition (finding H), `get_current_tenant_id()`, `pos_custom_access_token_hook`, the bodies of `post_grn_to_supplier_balance`, `record_supplier_payment`, `record_customer_payment`, trigger `process_credit_sale_payment`.
- **Unknown:** whether phase28, phase35 or phase36 are applied anywhere (finding M).


---

# PART B: THE BLUEPRINT

All objects named in Part B are **[PROPOSED]** unless explicitly marked **[IMPLEMENTED]** or **[REFERENCED]**. Proposed error codes continue the phase36 series (P0409 to P0413 exist): **P0414** quote expired or changed, **P0415** approval required, **P0416** business not eligible (participation, verification or suspension), **P0417** no active commercial agreement for this charge, **P0418** catalogue conflict (duplicate or merge in progress).

---

# Section 1: Product vision and scope

## 1.1 What the Umova Supply Chain Network is

The Umova Supply Chain Network (the **Network**) is a shared marketplace and procurement layer, built on top of the existing My Business POS/ERP, where businesses publish what they sell, find what they need, compare suppliers on total cost, order, track delivery, receive goods, and have the result land correctly in their own books and stock, without double entry.

Today the Network is branded in the app as **My Business Network** (`navConfig.js`, `NetworkWorkspace.jsx`) and implements a single-supplier, single-product-line, wholesale-style ordering flow (Part A). This blueprint expands it into the full Supply Chain Network. Existing function names, tables and screens stay; the expansion is additive.

## 1.2 Purpose

1. Let small and medium businesses find reliable suppliers and compare real, total, delivered cost.
2. Let manufacturers, distributors and wholesalers reach buyers beyond their own phone book, with private contract prices for approved relationships.
3. Replace phone, WhatsApp and paper ordering with a traceable order, delivery and receiving record.
4. Feed each business's own My Business records (purchases, stock, payables, sales, receivables) automatically and exactly once.
5. Give consumers free discovery of products and nearby retailers (Section 1.5).

## 1.3 Participating parties

| Party | Who | Can do |
|---|---|---|
| **Business account** | One `pos_tenants` row (**[REFERENCED]**; see A.7.3-J). May be a manufacturer, distributor, wholesaler, retailer or other trader | Buy, sell, or both (Section 1.4) |
| **Staff user** | A `pos_staff` member of a business (owner, manager, cashier, storekeeper, accountant, hr_officer templates, **[IMPLEMENTED]** in phase28) | Whatever the business's permission keys allow |
| **Consumer** | A member of the public, no account required | Free, read-only discovery of products and retailers (Section 1.5). Cannot place network orders |
| **Umova platform administrator** | Umova staff holding a platform-level role **[PROPOSED]**; no such identity exists today (A.7.1) | Verify businesses, curate the catalogue, set logistics rates, resolve disputes, record commercial agreements, all audited |
| **Delivery operator** | Out of scope for accounts in the first release. Delivery is performed by the seller (or the seller's arranged carrier) and recorded by the seller | Status updates are entered by the seller; buyer confirms receipt |

## 1.4 One business account: buyer, seller or both

- A business account is **not** locked to a role. The same account can publish offers (seller) and place orders (buyer). **[IMPLEMENTED]** in principle today: phase36 lets one tenant do both, gated by permission keys, and blocks ordering from yourself (`network_submit_order`: "You cannot order from your own business").
- **[PROPOSED]** `network_business_profiles.trade_roles text[]` records the roles the business has chosen (`BUYER`, `SELLER`; default both) for display and filtering. It is not a security boundary: eligibility to act is `participation_status = 'ACTIVE'` plus the staff member's permission keys.
- A wholesaler buys from manufacturers and resells to retailers under one account. Buying creates **purchase** records; selling creates **sale** records; the two never mix (Section 8).
- Trade type (`MANUFACTURER`, `DISTRIBUTOR`, `WHOLESALER`, `RETAILER`, `OTHER`) is a profile attribute used for discovery filters and reporting; a business may carry more than one.
- A business may not be both parties to one order (existing CHECK `buyer_tenant <> supplier_tenant`).

## 1.5 Consumers: free access to product and retailer discovery

**Requirement.** Consumers can find products and retailers on the Network at no cost, now and permanently.

**Status today.** **Not implemented.** Every network function needs a signed-in business session and is granted only to `authenticated` (phase36 "who may call what"); the only price exposed is the business-to-business `network_price`.

**Design rules [PROPOSED]:**

1. Consumer discovery is a **separate, read-only, allow-listed path**: dedicated functions `network_public_*` granted to `anon` and `authenticated`, returning only approved public fields. It never reuses the business search function.
2. A product or retailer appears to consumers **only if the business opted in** (`network_offers.consumer_visible`, `network_business_profiles.public_listing`). Default is off. Business-to-business offers do not become public automatically.
3. Consumers see: product identity (name, brand, pack size, image), a **retail price chosen by the seller for the public channel** (never `network_price`, never contract prices, never cost), an availability band, and retailer name, address area, opening hours and contact details the retailer chose to publish.
4. Consumers do **not** create accounts, are not tracked individually, and cannot order, reserve or pay through the Network in this blueprint. Their access is never charged and no consumer-facing charge table exists (Section 9.6).
5. Rate-limit and abuse-protect the public functions (Section 10.8).
6. **[OWNER]** D6: where the consumer price comes from (a dedicated public price per offer versus the seller's POS selling price) and whether to show it at all.

## 1.6 Relationship with the existing My Business POS

| Principle | Meaning |
|---|---|
| **Network records are shared; business records stay private** | The Network holds the offer, the order, the shipment and the dispute, which both parties legitimately see. Each business's own purchase order, GRN, stock, sale, customer and supplier records stay in that business's `lb_*` tables, visible only to that business (Section 8) |
| **Reuse, do not fork** | Network purchases must produce the same GRN, stock movement, supplier balance and audit rows as a hand-entered purchase, so existing screens, reports and ledgers keep working |
| **Each side writes only its own records** | A supplier's session never writes into a buyer's tables, and vice versa. The permission triggers (phase28 section 8) and tenant isolation both forbid it. Each side mirrors the shared order into its own books when that side acts (Section 8.2) |
| **Simple My Business experience** | Network screens use the existing card kit, green and gold identity, plain language and the permission model. A shopkeeper who never opens the Network sees no change |
| **POS keeps working offline** | The till, shifts and offline sales are untouched. Network operations require internet and say so plainly (as today) |

## 1.7 Scope

**In scope:** shared catalogue, offers with price breaks, discovery, comparison, verification, profiles, centrally priced logistics and landed cost, multi-supplier checkout, purchase orders and approvals, full order/shipment/invoice/payment status model, receiving, proof of delivery, disputes, ERP integration, supplier performance, price history, analytics, commercial agreements and fees (only once agreed), consumer discovery, platform administration.

**Out of scope for this blueprint (may be added later):** consumer ordering or payments; Umova holding or moving customer funds (escrow, wallets); Umova operating its own delivery fleet or hiring drivers; cross-border trade, customs and foreign currency (KES only); per-branch publishing (D14); automatic third-party carrier integration; machine-learning recommendations.

## 1.8 Glossary

| Term | Meaning |
|---|---|
| Offer | One seller's listing of one of its products on the Network (`network_offers`, **[IMPLEMENTED]**) |
| Network product | The shared product identity many sellers' offers point to (`network_products`, **[PROPOSED]**) |
| Order | A buyer's order to **one** supplier (`network_orders`, **[IMPLEMENTED]**). A multi-supplier checkout creates several orders |
| Checkout | One buyer action that creates one order per supplier (`network_checkouts`, **[PROPOSED]**) |
| Shipment | One physical delivery movement, possibly carrying goods for several orders (`network_shipments`, **[PROPOSED]**) |
| Quote | The server's priced snapshot of goods + delivery + charges, valid for a short time (`network_delivery_quotes`, **[PROPOSED]**) |
| Landed cost | Everything the buyer pays to have the goods delivered: goods + delivery + applicable charges (Section 5.8) |
| Mirror record | The buyer's purchase/GRN or the seller's sale created in that business's own books from the shared order (Section 8) |

---

# Section 2: Complete functional requirements

**Format.** Each feature lists: **Status** (what exists), **User actions**, **System behaviour**, **Validation rules**, **Expected outcomes**. Requirement IDs (for example `FR-CAT-3`) are for traceability from the roadmap and tests. "Server" always means a `SECURITY DEFINER` database function. The browser never decides tenant, price, permission or state (the phase36 rule, **[IMPLEMENTED]**, is kept for every new function).

## 2.1 Universal product catalogue

**Status.** Not implemented. Offers point at each seller's private `lb_products` row (A.2 §3). **[PROPOSED]** `network_products` (Section 4).

- **User actions.** A seller publishing an offer picks the matching network product (search by barcode or name), or proposes a new one. A buyer browses products and sees all sellers for one product. An admin reviews proposals, merges duplicates, corrects fields.
- **System behaviour.**
  - FR-CAT-1: every offer links to exactly one network product (`network_offers.network_product_id`); legacy offers without a link keep working and are shown as "unmatched" until linked.
  - FR-CAT-2: barcode lookup runs first (`network_product_barcodes`); a unique active barcode match auto-links.
  - FR-CAT-3: a seller may propose a new network product when no match exists (default Option A, D2): it is created `PENDING_REVIEW`, linked immediately for the seller, and queued for admin review.
  - FR-CAT-4: duplicate candidates are detected on proposal and by an admin-run scan (Section 4.6).
  - FR-CAT-5: merges are admin-only, atomic, reversible by audit record, and repoint offers and barcodes (Section 4.7).
  - FR-CAT-6: the catalogue never exposes any seller's SKU, cost, stock or private `lb_products` id.
- **Validation rules.** Name 2 to 160 characters; brand optional but normalised; pack size and unit required together; barcode 3 to 48 characters of `A-Z a-z 0-9 - _ .` (same rule as `isValidBarcode`, **[IMPLEMENTED]**); EAN-13/UPC checksum failure is a **warning**, not a block (MSME labels are often non-compliant, as the code's own comment notes); an active barcode may belong to only one network product (P0418 on conflict).
- **Expected outcomes.** One product identity per real-world item; many sellers' offers under it; comparison and "same product, many sellers" views are exact rather than name guesses.

## 2.2 Product publishing and visibility

**Status.** **[IMPLEMENTED]** for single offers: `network_publish_offer`, `network_set_offer_status`, `network_my_offers`, `network_set_buyer_price`; `PublishSheet.jsx`, `MyOffersPage.jsx`. Pause / update / remove work (A.2 §3).

- **User actions.** Seller (permission `products.manage`): publish a product with price mode (show price or let buyers ask), network price, minimum order, price breaks, validity dates, delivery terms, stock display choice, accept-new-buyers choice, and (new) consumer visibility with a public price. Pause, resume, remove, edit; set a contract price for one connected buyer.
- **System behaviour.**
  - FR-PUB-1: visibility has three independent switches per offer: **business channel** (ACTIVE / PAUSED / REMOVED, existing), **consumer channel** (`consumer_visible`, new), and **new-buyer access** (`accept_new_buyers`, existing).
  - FR-PUB-2: an offer is shown in the business channel only if the seller's profile is `ACTIVE` (approved tenant today; participation status in future), the underlying private product is active, and today is inside `valid_from`..`valid_until` when set.
  - FR-PUB-3: prices on offers are stored in `network_price` and price-break rows; changing any price appends a row to `network_offer_price_history` (Section 2.21).
  - FR-PUB-4: contract prices stay visible only to the one buyer, and only while connected (existing rule in `network_search_offers`).
  - FR-PUB-5: **delivery fee is no longer entered by sellers for network pricing** (A.3-C). `delivery_fee` stays readable on legacy rows; new offers carry delivery terms (areas, lead time, policy) but no price. Existing orders keep their stored fee as history.
- **Validation rules.** Existing: price greater than zero when shown, minimum order greater than zero, private product must be the seller's and active. New: `valid_until` after `valid_from`; price breaks per FR-QD rules (2.6); consumer price required when `consumer_visible` and greater than zero; a network product link is required before an offer may be `consumer_visible`.
- **Expected outcomes.** Sellers control exactly who sees what and at which price; private cost and exact stock are never exposed.

## 2.3 Supplier and retailer discovery

**Status.** Supplier discovery is partial: buyers find suppliers only through offers (`supplier_name` in search results) and connect from there (`network_request_connection`; `MySuppliersPage.jsx`). There is no directory, no location search, and no consumer path.

- **User actions.** *Business:* browse a supplier directory; filter by trade type, county or town, verified status, products carried, delivery to my area; open a supplier profile; request a connection. *Consumer:* search retailers near a place, by product, or by name; open a retailer's public page (name, address, hours, phone, products they chose to list).
- **System behaviour.**
  - FR-DISC-1: business directory function `network_search_suppliers` [PROPOSED] returns approved profile fields only (Section 2.8) with product counts, verification level and performance summary (2.20).
  - FR-DISC-2: location filtering uses coordinates and county/town on `network_business_locations` (Section 5.3). Where a business has no location, it is still discoverable but is excluded from distance sorting and shown as "location not set".
  - FR-DISC-3: consumer functions `network_public_search_products` and `network_public_search_retailers` return only opted-in rows and only public fields (Section 1.5).
  - FR-DISC-4: results are paginated server-side (default 30, max 100, same as today).
- **Validation rules.** Search text trimmed, maximum 100 characters; radius maximum 500 km; coordinates validated to Kenya's bounding region plus margin (decision D5 for any wider range); anonymous callers are rate-limited (10.8).
- **Expected outcomes.** Businesses find suppliers by what they carry and where they are. Consumers find retailers and products for free without an account.

## 2.4 Product search and filtering

**Status.** **[IMPLEMENTED]** `network_search_offers`: text (name, supplier name, category, exact barcode), exact category, sorts price / delivery / moq / A-Z, paging. Gaps: brand, supplier, location, availability filters are missing or client-side; landed-cost and distance sorts missing; no index support; "relevance" is alphabetical (A.7.1).

- **User actions.** Type a name, brand or scan/enter a barcode; filter by category (tree), brand, supplier, location or delivery area, availability (in stock only), orderable only, verified suppliers only, price range, minimum-order limit; sort by price, **landed cost**, delivery time, MOQ, distance, supplier rating; switch between "all offers" and "grouped by product".
- **System behaviour.**
  - FR-SRCH-1: **all** filters execute in the database so a page of 30 contains 30 matches (fixes A.3-F and the client-side filter issue).
  - FR-SRCH-2: barcode search also matches `network_product_barcodes` (carton and pack barcodes) and returns the pack quantity so the buyer sees which pack it is.
  - FR-SRCH-3: text search uses trigram or full-text indexes (Section 7.9) and a real relevance rank (exact barcode, then exact name, then prefix, then contains).
  - FR-SRCH-4: landed-cost sort requires a **delivery destination** (the buyer's saved location or address) and a **quantity**; without them the sort is disabled with a plain explanation rather than guessing.
  - FR-SRCH-5: grouped view returns one row per network product with the number of sellers, lowest price, lowest landed cost, and the offers beneath.
- **Validation rules.** `p_limit` clamped 1 to 100 (existing); unknown sort value falls back to relevance; negative quantity rejected (22023).
- **Expected outcomes.** Fast, accurate, server-side filtering. No hidden matches on later pages.

## 2.5 Price comparison

**Status.** **[IMPLEMENTED]** `CompareSheet.jsx` compares up to 3 offers (`FindStockPage.jsx` caps at 3) on `est_total_at_min`, delivery days and MOQ with best-per-row marks and no single winner (`compareBest` in `networkHelpers.js`). The compared total is price times MOQ plus the seller's flat fee only (A.2 §6).

- **User actions.** Select offers (same product or substitutes) and a **quantity**; open the comparison; see goods cost, delivery cost, charges and landed cost side by side; change quantity and see everything recompute.
- **System behaviour.**
  - FR-CMP-1: comparison is computed by the server (`network_compare_offers(offer_ids, quantity, destination)`) using price breaks (2.6), the logistics quote (Section 5) and charges, never by the browser.
  - FR-CMP-2: rows: unit price at this quantity, goods subtotal, delivery cost, additional charges, **total landed cost**, cost per base unit, delivery time, MOQ, availability band, supplier verification level, supplier performance summary, price validity.
  - FR-CMP-3: marks the best value **per row**; there is **no overall winner** (existing principle kept). Unknown values never win.
  - FR-CMP-4: offers below their minimum order at the chosen quantity are shown as "below minimum (needs N)" rather than silently compared.
  - FR-CMP-5: comparison of different pack sizes normalises to cost per base unit and says so.
- **Validation rules.** 2 to 4 offers (this blueprint raises the cap from 3 to 4, **[TECH]**); quantity greater than zero; all offers visible to the caller.
- **Expected outcomes.** An honest, like-for-like total-cost comparison.

## 2.6 Quantity discounts and minimum orders

**Status.** Not implemented. Today: one `network_price`, one `min_order_qty` per offer (A.2 §3).

- **User actions.** Seller defines tiers: "from 10 units KES X, from 50 units KES Y", optional validity per tier and a minimum order quantity and (optionally) an order multiple. Buyer sees the tier table and the price that applies at the chosen quantity.
- **System behaviour.**
  - FR-QD-1: `network_offer_price_breaks(offer_id, min_qty, unit_price, valid_from, valid_until)`. The applicable price is the tier with the greatest `min_qty` not above the order quantity and valid today; below the first tier the base `network_price` applies.
  - FR-QD-2: price is **per-line, whole-quantity** (the tier price applies to all units of that line, not marginal units), stated explicitly on screen. **[OWNER]** D8 confirms this (the alternative is marginal tiers).
  - FR-QD-3: contract prices (`network_offer_buyer_prices`) override tiers unless the seller has also set a contract price for the quantity (D8 default: the lower of contract price and tier price applies; the buyer is never charged more than the public tier).
  - FR-QD-4: minimum order quantity is enforced at submit (existing behaviour: message "The minimum order for ... is ...", code `22023`) and at quote time.
  - FR-QD-5: optional `order_multiple` (for example cartons of 12); quantity must be a multiple.
- **Validation rules.** Tiers strictly increasing in `min_qty` and non-increasing in `unit_price`; first tier `min_qty` at least the offer MOQ; `unit_price` greater than zero; no overlapping validity for the same `min_qty`; at most 10 tiers per offer.
- **Expected outcomes.** The buyer's total is correct for the quantity they actually want, and the same figure is used in search, comparison, quote and order.

## 2.7 Supplier verification

**Status.** Not implemented. `pos_tenants.status = 'approved'` is the only gate today (A.2 §11); the visible statuses elsewhere in the code are `pending`, `rejected`, `suspended`, `approved` (phase28 `_pos_staff_has`).

- **User actions.** Business submits verification details and documents (business registration, tax registration number, address proof, contact person, optional trade references). Admin reviews, approves, rejects with reason, requests more information, suspends or revokes. Buyers see a clear badge and what it means.
- **System behaviour.**
  - FR-VER-1: levels: `NONE` (approved to use My Business only), `PENDING`, `VERIFIED`, `REJECTED`, `SUSPENDED`. The word "Verified" is shown only for `VERIFIED` and links to "what we checked".
  - FR-VER-2: `network_verifications` stores submitted documents (private storage bucket, tenant-scoped; Section 10.5), reviewer, decision, reason, dates, expiry.
  - FR-VER-3: verification can expire (default 12 months, **[TECH]**) and returns to `PENDING` for review; suspension immediately hides the business's offers from discovery and blocks new orders to or from it (existing orders continue to a safe end state; Section 6.9).
  - FR-VER-4: whether **unverified** businesses may trade at all, or only verified ones, is **[OWNER]** D10. Default: unverified approved businesses may trade, with the badge absent and a plain notice on first order.
  - FR-VER-5: every decision is written to the platform audit table (Section 7.8).
- **Validation rules.** Document types and size limits (10 MB, PDF/JPG/PNG); one active submission per business; decisions require a reason when rejecting or suspending; reviewer cannot be a staff member of the business being reviewed.
- **Expected outcomes.** Buyers can tell verified suppliers from the rest; Umova can remove bad actors quickly with a record of why.

## 2.8 Business profiles

**Status.** Not implemented. Only `business_name`, `phone`, `address` and a free-text `business_type` exist on `pos_tenants` (**[REFERENCED]**; seen in `phase1_tenant_business_link.sql` insert and `network_get_order`).

- **User actions.** Owner (permission `settings.manage`) maintains the Network profile: display name, description, logo, trade types and roles, products/categories carried, **locations** (head office, dispatch points with map pin and address), delivery areas, opening hours, contact methods, payment terms offered, whether publicly listed for consumers, and verification state. Buyers view a supplier's public profile.
- **System behaviour.**
  - FR-PROF-1: `network_business_profiles` holds the profile (one row per tenant); `network_business_locations` holds one or more locations (Section 5.3).
  - FR-PROF-2: profile fields have a **visibility class**: `PUBLIC` (consumers), `NETWORK` (verified or approved businesses), `CONNECTED` (accepted connections only), `PRIVATE`. Default for phone/email is `CONNECTED`. The existing practice of returning the counterparty phone on an order to both parties (A.3-F) is kept for parties to an order and noted in the privacy review.
  - FR-PROF-3: changing display name does not rewrite history: orders keep their name snapshots (existing `buyer_name` / `supplier_name`).
  - FR-PROF-4: setting a location is required to receive distance-based delivery quotes or to appear in location search.
- **Validation rules.** Display name 2 to 80 characters; at most 20 locations; coordinates valid; Kenyan phone format when given; image size and type limits; public listing requires at least one public location and contact.
- **Expected outcomes.** A trustworthy, structured identity for every participant, and the location data the logistics engine needs.

## 2.9 Procurement and multi-supplier shopping baskets

**Status.** Not implemented. One order is one supplier and, in the UI, one offer (`OrderSheet.jsx` sends one line). The server already accepts up to 50 lines for one supplier (`network_submit_order`) and rejects mixed suppliers (A.2 §8).

- **User actions.** Add offers from any suppliers to a **basket**; change quantities; see per-supplier groups with goods subtotal, delivery cost, charges and landed total, plus a grand total; choose delivery address and method per supplier (or one address for all); optionally ask the system to **consolidate** deliveries where suppliers share a pickup route (Section 5.9); submit once.
- **System behaviour.**
  - FR-BSK-1: baskets are saved on the server (`network_baskets`, `network_basket_lines`), so a buyer can continue on another phone or hand a basket to a colleague for approval. **[TECH]** (default saved; the alternative is browser-only).
  - FR-BSK-2: on checkout the server re-prices everything, builds one **quote** (Section 5.8), and creates a `network_checkouts` row plus **one `network_orders` row per supplier**, all in one transaction, each with its own reference and all linked by `checkout_id`.
  - FR-BSK-3: the checkout is idempotent on its `client_reference` (phase35 ledger, **[IMPLEMENTED]** mechanism).
  - FR-BSK-4: each order then proceeds independently (a rejection by one supplier never cancels the others). The checkout screen shows the group.
  - FR-BSK-5: basket lines whose offers become unavailable are flagged, not silently dropped.
- **Validation rules.** 1 to 50 lines per supplier, 1 to 10 suppliers per checkout (**[TECH]**); quantity at or above each offer's MOQ and a multiple of any order multiple; delivery address required for delivery; basket expires after 30 days of inactivity.
- **Expected outcomes.** One buying action, correct separate orders, one clear total.

## 2.10 Purchase orders

**Status.** The network order is today the shared record; the buyer's own `lb_purchase_orders` row is **not** created (reserved `buyer_record_id` column; Phase 6 per phase36 header). The existing PO screens (`PurchaseOrdersPage.jsx`) are for hand-entered POs.

- **User actions.** Buyer submits a basket or order; may print or share a PO document with a PO number; views, edits (only while unconfirmed), or cancels.
- **System behaviour.**
  - FR-PO-1: the network order reference (`NET-YYMM-nnnnnn`, **[IMPLEMENTED]**, sequence-based) is the shared PO identifier on both sides.
  - FR-PO-2: when the order is **submitted** (or approved, if approval applies), the server creates the buyer's own `lb_purchase_orders` + items (purchase type `PURCHASE_ORDER`) in the buyer's tenant and stores its id in `buyer_record_id` (Section 8.3). Number from a server sequence (the browser's count-based numbering is not used).
  - FR-PO-3: the PO captures the quote snapshot: unit prices after tiers, delivery allocation, charges and landed total.
  - FR-PO-4: edits after supplier confirmation are not allowed; changes go through cancel and re-order or, in future, a change-request flow (out of scope).
- **Validation rules.** As 2.9; PO created only when the buyer's permission includes `purchases.create` (the phase28 trigger `trg_pos_perm_lb_purchase_orders_*` also enforces `purchases.create` or `inventory.receive`).
- **Expected outcomes.** Every network order has a matching PO in the buyer's books, created once.

## 2.11 Order approvals

**Status.** Not implemented. (Existing permission `payments.approve` is about payments, not purchases.)

- **User actions.** Owner sets an approval threshold (amount, optionally per supplier or per category). A staff member's order above the threshold goes to **PENDING_APPROVAL**; an approver approves or rejects with a note; the requester is notified.
- **System behaviour.**
  - FR-APR-1: `network_approval_rules` per tenant (threshold in KES of landed total; approver permission). Default: no rule, no approval needed.
  - FR-APR-2: submitting above threshold stores the order as `PENDING_APPROVAL`, **without** sending it to the supplier and without reserving anything (reservations only happen at supplier confirmation anyway).
  - FR-APR-3: the approver must hold a permission the requester need not hold (**[OWNER]** D9: add `purchases.approve`, or reuse `settings.manage` meaning owner only; default proposal is a new key, defaulted to owner and manager templates).
  - FR-APR-4: a requester cannot approve their own order unless they are the owner and no other approver exists.
  - FR-APR-5: approval expires if the quote expires; the server re-quotes on approval and requires the approver to confirm if the total moved by more than the tolerance (default 2 percent, **[TECH]**).
- **Validation rules.** Threshold greater than zero; at least one active approver exists before a rule can be saved.
- **Expected outcomes.** Spending controls without slowing small orders.

## 2.12 Shipment tracking

**Status.** Only the order status words (`DISPATCHED` etc.). No shipment entity, no in-transit or delivery milestones (A.2 §7).

- **User actions.** Seller: create a shipment for dispatched goods (vehicle category, vehicle registration and driver contact optional, expected delivery date), update milestones (Dispatched, In transit, Arrived, Out for final delivery, Delivered, Delivery failed), attach dispatch photos or documents, link several orders to one shipment (consolidated). Buyer: see a live timeline, expected date, who is carrying it, and any delay notes.
- **System behaviour.**
  - FR-SHP-1: `network_shipments` and `network_shipment_orders` (Section 7.3). Shipment status is a **separate state machine** from order status (Section 6.5).
  - FR-SHP-2: dispatching quantities (existing `network_dispatch_order`, **[IMPLEMENTED]**) is extended to attach the dispatched quantities to a shipment; partial dispatches create more than one shipment for one order.
  - FR-SHP-3: each shipment update appends an immutable event with actor, time and optional note and location (a coarse place name, not live GPS in this blueprint).
  - FR-SHP-4: shipment `DELIVERED` does **not** set the order to received. Only the buyer's receiving does (existing principle: dispatch does not mark anything received).
  - FR-SHP-5: overdue shipments (past expected date without Delivered) are flagged to both sides and counted in supplier performance.
- **Validation rules.** Only the seller of every linked order may update a shipment; milestones follow the transitions in Section 6.5; delivery date not before dispatch date; shipment quantities per order line cannot exceed confirmed minus already dispatched.
- **Expected outcomes.** Buyers know where their goods are; sellers keep one auditable delivery record.

## 2.13 Goods receiving

**Status.** Not implemented for the network. `qty_received` and `buyer_product_id` columns exist; no function writes them; `OrderDetail.jsx` says "Recording what you received through the network is coming in the next update" (**[IMPLEMENTED]** text). The existing hand-entered receiving (`goodsReceivedService`, `GoodsReceivingPage.jsx`) is a browser multi-step write (A.7.2).

- **User actions.** Buyer (permission `inventory.receive`) opens the order or shipment, enters per line: quantity received good, quantity damaged, quantity missing (derived), wrong item; batch and expiry where tracked; notes and photos; maps any unmapped line to one of the buyer's own products (or creates one); confirms receipt.
- **System behaviour.**
  - FR-RCV-1: `network_receive_order(order_id, client_reference, lines, note)` runs in **one transaction** and is idempotent on its reference (Section 8.4).
  - FR-RCV-2: for each line it validates `received_good + damaged <= dispatched - already_received`, writes `qty_received`, sets order status `PARTIALLY_RECEIVED` or `RECEIVED` by quantities, and records an `network_order_issues` row for any damaged, missing or wrong quantity.
  - FR-RCV-3: **only accepted (good) quantity** is stocked in. Stock, GRN, cost, supplier balance and PO roll-up are written exactly as a normal GRN would (Section 8.4).
  - FR-RCV-4: any discrepancy opens a dispute draft the buyer can submit (2.15); receiving the good part is never blocked by a discrepancy on another line.
  - FR-RCV-5: a second receive call for later arrivals adds to `qty_received` (partial receiving).
- **Validation rules.** Quantities not negative; no receiving above dispatched; line must be mapped to a buyer product (or created) when the product is tracked; only the buyer side may receive; order must be `DISPATCHED` or `PARTIALLY_RECEIVED` (P0413 otherwise).
- **Expected outcomes.** Accepted goods appear in the buyer's stock and payables exactly once; shortages and damage are recorded structurally.

## 2.14 Proof of delivery

**Status.** Not implemented (no document or photo table, A.2 §7).

- **User actions.** Seller captures proof of dispatch (loading photo, dispatch note). Seller or driver records delivery (recipient name, time, signature or photo, optional one-time confirmation code). Buyer acknowledges receipt on screen.
- **System behaviour.**
  - FR-POD-1: `network_order_documents` stores type (`DISPATCH_NOTE`, `DELIVERY_PHOTO`, `SIGNATURE`, `RECEIPT_PHOTO`, `INVOICE`, `CREDIT_NOTE`, `OTHER`), file reference in a private bucket, uploader, time and size. Files are never public; access is by short-lived signed URL after a server check that the caller is a party to the order (or an admin on a dispute).
  - FR-POD-2: proof is immutable: replacing a file adds a new row and keeps the old one.
  - FR-POD-3: the optional delivery code is generated at dispatch, shown to the buyer, and entered by the carrier; a matching code marks `DELIVERED` with strong evidence. **[TECH]** optional feature, off by default.
  - FR-POD-4: proof is required before a shipment may be marked `DELIVERED` only if the platform setting `require_pod` is on (default off, **[OWNER]** D11).
- **Validation rules.** Allowed types JPG, PNG, PDF; 10 MB maximum; at most 10 documents per shipment; virus and type check on upload.
- **Expected outcomes.** Disputes about "did it arrive" are answered with evidence rather than memory.

## 2.15 Dispute management

**Status.** Minimal: `network_dispute_order` flips status to `DISPUTED` with a free-text reason, buyer only, only from `DISPATCHED` or `PARTIALLY_RECEIVED`; there is no exit, resolution, message thread or admin role (A.2 §7).

- **User actions.** Buyer raises a dispute (type, affected lines and quantities, claimed amount, evidence). Seller responds (accept, offer credit, offer replacement, reject with reason, propose return). Both exchange messages. If unresolved, either may escalate to Umova. Admin reviews evidence and records a decision. Parties confirm closure.
- **System behaviour.**
  - FR-DSP-1: structured tables `network_disputes`, `network_dispute_lines`, `network_dispute_messages` (Section 7.3); the order status is not the dispute state: the order carries a derived `has_open_dispute` flag (and may still show `DISPUTED` for compatibility, Section 6.7).
  - FR-DSP-2: dispute types: `DAMAGED`, `SHORT_DELIVERY`, `WRONG_ITEM`, `QUALITY`, `PRICE_MISMATCH`, `LATE_DELIVERY`, `NOT_DELIVERED`, `OTHER`.
  - FR-DSP-3: resolutions: `CREDIT_NOTE`, `REPLACEMENT`, `REFUND_RECORDED`, `RETURN_AND_CREDIT`, `CLAIM_REJECTED`, `WITHDRAWN`. A resolution that moves money or stock creates the matching **adjustment records on each side** through server functions (Section 8.6), never by hand.
  - FR-DSP-4: response windows (default seller 3 business days, escalation after 7, **[OWNER]** D11) are recorded; breaches count in supplier performance.
  - FR-DSP-5: disputes cannot be deleted; messages are append-only.
  - FR-DSP-6: undisputed lines continue normally (partial receiving and payment of the undisputed part are allowed).
- **Validation rules.** A dispute needs at least one line and a reason of at least 10 characters; claimed quantity cannot exceed received or dispatched for that line; evidence file rules as 2.14; only parties and admins may read or write.
- **Expected outcomes.** Problems are resolved in a recorded, fair process that corrects both businesses' books.

## 2.16 Logistics pricing

**Status.** Not implemented; the current model conflicts with the requirement (supplier-set `delivery_fee`, `greatest()` across lines; A.2 §5, A.3-C).

- **User actions.** *Admin:* maintain vehicle categories, rates per km with effective dates, adjustments, and delivery policies. *Seller:* choose delivery policy options the admin permits (for example "collection allowed", "free delivery above N", delivery areas), set dispatch location(s) and the vehicle category normally used. *Buyer:* see the delivery cost before confirming.
- **System behaviour.** Fully specified in Section 5. In summary: delivery price is computed by the server from the dispatch and destination coordinates, verified road distance, the centrally administered rate in force on the quote date, vehicle category, weight and volume, and the policy; the result is stored as a snapshot on the order.
- **Validation rules.** See Section 5.11.
- **Expected outcomes.** One transparent, auditable delivery price, set centrally and not by each distributor.

## 2.17 Total landed cost

**Status.** Partial only: `est_total_at_min = price × MOQ + delivery_fee` (A.2 §6). Ignores the quantity the buyer wants, discounts and charges.

- **User actions.** See the landed-cost breakdown in search results (when destination and quantity known), in comparison, in the basket, and in a final **confirmation screen** that must be acknowledged before the order is submitted.
- **System behaviour.**
  - FR-LC-1: `landed_total = goods (after price breaks) + delivery (allocated) + applicable additional charges`, each a separate line, computed by one server function used by search, compare, basket and order (Section 5.8).
  - FR-LC-2: the order **cannot be submitted** without a valid, unexpired quote id; the server compares `expected_total` against the recomputed total and raises P0414 or P0410 if different.
  - FR-LC-3: platform fees (Section 9) are **not** added to the buyer's landed cost unless a recorded agreement says the buyer pays them (D13), and are always shown as their own labelled line.
- **Validation rules.** Quote valid for 30 minutes by default (**[TECH]**); expired quote needs re-quote; rounding to 2 decimals using a stated rule (Section 5.8).
- **Expected outcomes.** No surprises: the buyer sees and accepts the full delivered cost before any order exists.

## 2.18 Inventory integration

**Status.** Seller side: read-only availability bands from `lb_inventory` less active reservations (`_net_available`, **[IMPLEMENTED]**); no stock movement from the Network (Phase 6). Buyer side: none.

- **User actions.** Seller chooses whether to show stock bands; sees available-versus-reserved on My Offers; dispatches (which moves stock out). Buyer maps network lines to own products, receives (which moves stock in), and may start a network search from a low-stock item ("reorder from the network").
- **System behaviour.** Specified in Section 8. Highlights: reservation at supplier confirmation (existing); stock-out at dispatch for the dispatched quantity with a normal `SALE` movement; reservation set to `CONSUMED`; stock-in at receiving for accepted quantity with a normal `PURCHASE_RECEIPT` movement and the existing weighted-average cost rule; the till's stock check must respect active network reservations (D12).
- **Validation rules.** No stock-out beyond the reserved quantity at dispatch; untracked products (`track_inventory = false`) skip stock movements but still create sale/purchase records (matches `applyStockMovement` behaviour, **[IMPLEMENTED]**).
- **Expected outcomes.** Stock on both sides is correct, once, with a movement trail identical in shape to normal activity.

## 2.19 Payment and financial records

**Status.** `invoice_status` (`NOT_INVOICED`) and `payment_status` (`UNPAID`) columns exist on `network_orders`, unconstrained text, never changed by any function (**[IMPLEMENTED]** structure only).

- **User actions.** Seller issues an invoice (or the system generates one at dispatch, per D4). Buyer records a payment made (method, reference, amount, date). Seller confirms receipt of the payment. Either side sees invoice and payment state, the balance, and downloads documents.
- **System behaviour.**
  - FR-PAY-1: in this blueprint the Network **records** payments; it does **not hold or move funds** (no escrow, no wallet). Payment happens outside (cash, bank, M-Pesa) and is recorded by both sides.
  - FR-PAY-2: `network_order_payments` stores each payment claim (amount, method, reference, date), made by the buyer, status `CLAIMED`, then `CONFIRMED` or `DISPUTED` by the seller. Order `payment_status` is derived: `UNPAID`, `PARTIALLY_PAID`, `PAID`, `OVERPAID`, `REFUNDED`.
  - FR-PAY-3: confirming a payment calls the existing server routines for each side's own ledgers: the buyer side through `record_supplier_payment` (**[REFERENCED]**), the seller side through `record_customer_payment` (**[REFERENCED]**), each in that side's own session (Section 8.5).
  - FR-PAY-4: tax invoicing (KRA eTIMS) is part of the seller's existing sale flow (`etims` phases 48 to 51 exist in the repo); how a Network sale interacts with it is **[LEGAL]** and decision D4. Not designed here beyond the hook.
  - FR-PAY-5: Umova processing payments itself (for example M-Pesa collection for fees) is a separate commercial and regulatory step (Section 9, 10.9).
- **Validation rules.** Amount greater than zero; not above the invoiced balance (overpayment needs explicit flag); payment reference unique per business and method where a reference is given; reversal only by a recorded counter-entry.
- **Expected outcomes.** Both sides' balances agree because both are produced from the same confirmed records.

## 2.20 Supplier performance

**Status.** Not implemented. Ratings: none (A.2 §4).

- **User actions.** Buyer sees a supplier performance summary (and, optionally, leaves a rating after a completed order). Supplier sees its own scorecard.
- **System behaviour.**
  - FR-PERF-1: metrics computed from the order, shipment and dispute events: confirmation response time, **fill rate** (quantity dispatched over confirmed), **on-time delivery rate** (delivered on or before expected date), **order accuracy** (lines with no discrepancy), **dispute rate**, **price accuracy** (orders where the confirmed price equalled the quoted price), cancellations by supplier after confirmation.
  - FR-PERF-2: shown to buyers only after a minimum sample (default 5 completed orders in the last 12 months, **[TECH]**), otherwise "not enough history yet".
  - FR-PERF-3: buyer star ratings, if enabled (D10), are accepted only for `COMPLETED` orders the buyer actually placed, one per order, edit window 7 days; they are labelled "verified purchase".
  - FR-PERF-4: metrics are stored as periodic rollups (`network_supplier_metrics`) and recomputed by a scheduled job, never by browser code.
- **Validation rules.** A business cannot rate itself or a counterparty it has no completed order with; rating text moderated (length limit, admin can hide).
- **Expected outcomes.** Reliable suppliers become visible; unreliable ones can be spotted from facts, not opinion.

## 2.21 Price history

**Status.** Not implemented.

- **User actions.** Buyer opens a product or offer and sees how the price has moved (chart and table) for the visible seller prices; seller sees its own price history and how it compares to the (aggregated) market range.
- **System behaviour.**
  - FR-HIST-1: a trigger appends to `network_offer_price_history(offer_id, network_product_id, price_before, price_after, min_qty_context, changed_at)` on every change of `network_price` or a price break. Rows are append-only.
  - FR-HIST-2: buyers see history only for offers they can see; **contract prices are never included** except to the buyer they belong to.
  - FR-HIST-3: market range (lowest, median, highest across visible sellers) is shown only when at least 3 sellers contribute (protects individual sellers).
  - FR-HIST-4: retention at least 24 months.
- **Validation rules.** None on input (system-generated).
- **Expected outcomes.** Buyers can judge whether a price is high or unusual; sellers are protected from being singled out.

## 2.22 Business analytics

**Status.** Not implemented for the Network.

- **User actions.** *Seller:* sales through the Network by product, buyer, area and period; offers views to orders conversion; fill and on-time rates; open orders. *Buyer:* spend by supplier and category; savings versus best alternative; supplier performance trend; open orders and outstanding payables from the Network. *Admin:* platform-level volumes, verification backlog, dispute ageing, catalogue health, commercial reporting (Section 9.7).
- **System behaviour.**
  - FR-AN-1: read-only SQL functions or materialised views per tenant, filtered by `get_current_tenant_id()` inside the function, never exposing another tenant's rows.
  - FR-AN-2: cross-business views are aggregates only, with a minimum of 5 contributors per cell (k-anonymity) to avoid revealing a single business's data.
  - FR-AN-3: advanced reports are a possible paid feature (Section 9.5) but the **basic** operational numbers (own orders, own sales) stay free.
  - FR-AN-4: report exports follow the existing `reports.export` permission (**[IMPLEMENTED]** key).
- **Validation rules.** Date ranges bounded (default maximum 24 months per query); heavy reports run as asynchronous jobs.
- **Expected outcomes.** Each side can see how it is doing; nobody can see anyone else's private numbers.

---

# Section 3: User journeys

Each journey lists the actor's action, what the server does, and what is written. "Mirror" records are the business's own `lb_*` rows (Section 8). Steps marked **(exists)** are **[IMPLEMENTED]** today; everything else is **[PROPOSED]**. Every server step is a `SECURITY DEFINER` function that takes the tenant from the session.

## 3.1 A retailer discovers and buys products

**Actor:** Wanjiru, owner of a retailer account with `purchases.create`. **Goal:** restock cooking oil and sugar at the lowest delivered cost.

| # | Step | System behaviour | Data written |
|---|---|---|---|
| 1 | Opens Network, Find Stock (exists) | `pos_require('purchases.create','inventory.view')`; shows search | none |
| 2 | Searches "cooking oil 2L" or scans a barcode | Server search; barcode matches shared catalogue first (2.4); grouped view shows each network product with the number of sellers | none |
| 3 | Sets her delivery location and a quantity | Saved location from her profile used; landed-cost sort enabled | none |
| 4 | Opens a product, sees tiers and the price at her quantity | Tier table, price validity, availability band, supplier verification badge, performance summary | none |
| 5 | Selects 3 sellers and compares (exists, extended) | `network_compare_offers`: goods, delivery, charges, landed total, per-unit, delivery time; best per row, no winner | none |
| 6 | Adds chosen offers (oil from Supplier A, sugar from Supplier B) to the basket | Basket saved server-side | `network_baskets`, `network_basket_lines` |
| 7 | Opens the basket | Groups by supplier; **server quote** per supplier and optional consolidation hint; expiry time shown | `network_delivery_quotes` (snapshot) |
| 8 | Reviews the **confirmation screen**: goods, delivery, charges, landed total per supplier and grand total | Cannot proceed without ticking "I have seen the total delivered cost" | none |
| 9 | Submits | One transaction: idempotent on `client_reference`; re-prices; checks MOQ, multiples, offer status, available stock (existing P0412 rule), quote validity (P0414), approval rule (P0415) | `network_checkouts`, two `network_orders` (`AWAITING_CONFIRMATION`) with lines and quote snapshot, events `SUBMITTED`, buyer-side `lb_purchase_orders` mirror, audit rows |
| 10 | Tracks both orders | Timeline per order (Section 6.2) | none |
| 11 | Supplier B rejects; Supplier A confirms | Independent orders; rejection does not affect A (FR-BSK-4); Wanjiru notified | order `CANCELLED/REJECTED`, `CONFIRMED` + reservations, events |
| 12 | Goods arrive; she receives (journey 3.5) | See 3.5 | GRN, stock, payable |

**Exceptions.** Price changed between quote and submit: P0410/P0414, screen re-shows new total (existing pattern). Offer paused meanwhile: P0411. Offline: "No internet. Nothing was changed." (existing mapping). Order above her approval threshold: goes to `PENDING_APPROVAL` (journey step 9 branches; approver acts, then it is sent). No suppliers deliver to her area: delivery shown as unavailable, collection offered.

**End state:** two orders with exact totals known up front; one confirmed, one rejected; purchase mirror exists for the confirmed one; nothing in stock yet.

## 3.2 A supplier publishes products and receives orders

**Actor:** Otieno, owner of a distributor with `products.manage` and `sales.create`. **Goal:** sell 40 products to businesses, with volume discounts, without exposing cost.

| # | Step | System behaviour | Data written |
|---|---|---|---|
| 1 | Completes Network profile and location (once) | Required for location search and delivery quotes | `network_business_profiles`, `network_business_locations` |
| 2 | Submits verification documents (optional but recommended) | Status `PENDING`; admin queue | `network_verifications` |
| 3 | My Offers, Publish: picks a product from his own items (exists) | Server lists his active `lb_products` | none |
| 4 | System suggests the shared product by barcode | Unique GTIN match auto-links; else suggestions; else "propose new product" | `network_offers.network_product_id`; or `network_products` (`PENDING_REVIEW`) + review item |
| 5 | Sets price mode, network price, MOQ, order multiple, price breaks, validity, delivery areas and lead time, stock display, new-buyer access, consumer visibility (optional) | Validates tiers (2.6); no delivery fee field | `network_offers`, `network_offer_price_breaks`, `network_offer_price_history`, audit |
| 6 | Sets a contract price for a connected buyer (exists) | Only connected buyers; private to that buyer | `network_offer_buyer_prices` |
| 7 | Receives an order | Notification; order in Sales list, status "Needs your answer" (existing wording) | none new |
| 8 | Opens it; sees lines, quote snapshot, delivery method and address | Buyer's private data limited to what the order needs | none |
| 9 | Confirms in full or in part (exists): edits confirmed quantities per line; may set "ship later" or "cancel remainder" per short line | Locks stock rows in fixed order, reserves, refuses over-reserve (P0412) | `qty_confirmed`, `network_reservations`, event `CONFIRMED`; **no ERP record yet** |
| 10 | Or rejects with a reason (exists) | Status `CANCELLED` with `cancelled_by = SUPPLIER` today; reason shown to buyer | event `REJECTED` |
| 11 | Marks preparing (exists), then dispatches (journey 3.3) | See 3.3 | see 3.3 |
| 12 | Sees scorecard and sales analytics | 2.20, 2.22 | none |

**Exceptions.** Not enough stock at confirm: P0412 with free quantity shown; he confirms less. Buyer cancels before confirmation: existing cancel (reservations, if any, released). Offer unlinked (no shared product): still orderable by business channel, flagged "unmatched" to him; consumer channel blocked.

**End state:** orders flow in with exact prices; reservation protects stock; his cost and exact stock were never visible to buyers.

## 3.3 A distributor manages orders and deliveries

**Actor:** the same distributor, dispatch clerk with `sales.create`. **Goal:** deliver three orders to one area in one trip.

| # | Step | System behaviour | Data written |
|---|---|---|---|
| 1 | Sees three `CONFIRMED` / `PREPARING` orders in the same county | Orders list filters by area and status | none |
| 2 | Selects them and chooses "Create shipment" | Server validates same seller, quantities not exceeding confirmed minus dispatched; suggests vehicle category from combined weight and volume (5.8) | `network_shipments`, `network_shipment_orders` |
| 3 | Reviews the consolidated route cost and the **allocation per order** (5.9) | Server computes route, total and per-order shares; if the allocated amounts differ from quotes shown to buyers at order time, the **quoted amount stands** for each buyer (the buyer is never charged more than they accepted); the difference is the seller's cost or saving, recorded for reporting | `network_shipment_allocations` (informational) |
| 4 | Dispatches (exists, extended): per line quantities; vehicle, driver contact, expected date, dispatch photo | One transaction, idempotent on its reference: updates `qty_dispatched`, sets order `DISPATCHED`, shipment `DISPATCHED`, **creates the seller's sale mirror and stock-out**, consumes reservations (Section 8.5) | events, `network_order_documents`, `lb_sales` + `lb_sale_items` + `lb_stock_movements`, reservations `CONSUMED` |
| 5 | Updates milestones: In transit, Arrived, Out for final delivery | Allowed transitions only (6.5); each appends an immutable event; buyer notified | `network_shipment_events` |
| 6 | Delivers: records recipient, time, photo or signature, or code | Shipment `DELIVERED`; order stays `DISPATCHED` until buyer receives | `network_order_documents`, event |
| 7 | One order fails (buyer absent) | Shipment line `FAILED_DELIVERY` with reason; redelivery creates a new shipment leg; repeated failures flagged | event, new shipment |
| 8 | Buyer disputes a shortage (journey 3.5) | Dispute opens; seller responds | dispute rows |
| 9 | Raises invoice (or auto at dispatch per D4); records payments as they come | Invoice and payment statuses update separately (6.6) | invoice document, `network_order_payments` |

**Exceptions.** Vehicle breakdown: seller adds a delay note and new expected date (event). Partial load: dispatch only part; the remainder stays reserved as "to follow" until dispatched or cancelled by the seller (cancel-remainder releases reservations). Quantity dispatched above confirmed: refused (22023, existing).

**End state:** one trip, three orders delivered or failed with proof, books updated at dispatch.

## 3.4 A wholesaler buys from manufacturers and resells

**Actor:** a wholesaler account used as **buyer** and **seller**. **Goal:** buy 500 cartons from a manufacturer, then offer them to retailers at a margin.

| # | Step | System behaviour | Data written |
|---|---|---|---|
| 1 | As buyer, orders 500 cartons (price break applied) | Journey 3.1 | buyer mirror PO |
| 2 | Receives goods | Journey 3.5; stock in at accepted quantity; weighted average cost updated by the existing rule | GRN, stock movement, supplier payable |
| 3 | As seller, publishes the same private product: his own network price (his margin) is stored on **his** offer; his purchase cost is in `lb_products.cost_price` / `lb_inventory.average_cost` and is **never** shown | Offer links to the same shared network product as the manufacturer's | `network_offers` |
| 4 | Retailers order; he confirms and dispatches | Journey 3.2 and 3.3; stock-out at dispatch at average cost for cost of goods | sale mirror, stock out |
| 5 | Sees margin per product in **his own** reports (sales price versus average cost) | Existing My Business reports; Network analytics add sales by buyer | none new |

**Rules.** The manufacturer cannot see that the wholesaler resells or at what price. A retailer comparing offers for the same shared product sees the manufacturer's and wholesaler's offers side by side as separate sellers. The wholesaler cannot order his own offers (CHECK). Reservations on his stock reduce what he can promise to retailers regardless of where the stock came from.

**End state:** one inventory position fed by purchases and drained by network (and POS) sales, with cost and margin private.

## 3.5 A retailer receives goods and updates inventory

**Actor:** a storekeeper with `inventory.receive`. **Goal:** record what actually arrived.

| # | Step | System behaviour | Data written |
|---|---|---|---|
| 1 | Opens the order (status `DISPATCHED`); sees dispatched quantities and shipment timeline | Own side only | none |
| 2 | Chooses "Receive goods" | Screen lists each dispatched line with expected quantity | none |
| 3 | Enters quantities: good, damaged, and notes/photos; for each unmapped line picks (or creates) the matching own product | Product map remembered for next time (`network_buyer_product_map`) | map row |
| 4 | Submits | **One transaction**, idempotent on `client_reference`: validates quantities; for the good quantity creates the GRN, `lb_grn_items`, stock movement `PURCHASE_RECEIPT` with weighted average cost, updates product cost price, rolls up the buyer's PO, posts the supplier payable (`post_grn_to_supplier_balance`) | `lb_goods_received_notes`, `lb_grn_items`, `lb_inventory`, `lb_stock_movements`, `lb_purchase_orders`/items, `lb_suppliers.outstanding_balance`, `network_order_lines.qty_received`, events, audit |
| 5 | Order becomes `PARTIALLY_RECEIVED` or `RECEIVED` | By quantities, not by the clerk's choice | status, timestamps |
| 6 | Damaged or short quantity | A draft dispute is offered with the discrepancy prefilled; he submits or discards | `network_order_issues`, optional `network_disputes` |
| 7 | Later delivery of the remainder | Another receive call adds to `qty_received` | as step 4 |
| 8 | Records payment (when paid) | Journey payment steps (2.19) | `network_order_payments`, `lb_supplier_payments`, balance down |
| 9 | Order auto-completes when fully received, no open dispute and payment settled (or per D4 rule) | `COMPLETED` | status, timestamp |

**Exceptions.** Double tap or retry: same reference returns the first result with `duplicate = true`, nothing posted twice. Browser dies mid-way: the transaction either committed fully or not at all (this is the point of the server function versus today's browser multi-step write, A.7.2).

**End state:** stock, cost, payable and order all agree; discrepancies are recorded.

## 3.6 A business operating as both buyer and seller

**Actor:** a mixed retailer-wholesaler with several staff.

| # | Step | System behaviour |
|---|---|---|
| 1 | Network home shows **Buying** and **Selling** sections with separate counts: "need your answer", "arriving", "awaiting approval", "overdue payments" | Each count comes from the same functions as the screens; a failed count shows an em dash, not an invented number (existing rule) |
| 2 | A cashier with only `sales.create` sees Selling only; a storekeeper with `inventory.receive` sees Buying (receiving) only | Per-permission visibility (existing pattern in `NetworkWorkspace.jsx`) |
| 3 | Same product both sold and bought | One `lb_products` row, one inventory position, one shared network product; offers and orders are separate |
| 4 | Staff tries to order his own business's offer | Refused by the server (existing) and hidden in search (`o.tenant_id <> v_me`, existing) |
| 5 | Month end | Network purchases appear in Purchases and Supplier balances; Network sales appear in Sales and Customer balances; the Network analytics page offers both views with no mixing |

**Rule.** A purchase never reduces a sales figure and a sale never reduces a purchase figure; each lands in the matching existing ledger.

---

# Section 4: Shared product catalogue architecture

## 4.1 Three layers, never mixed

| Layer | What it is | Owner | Visible to | Where it lives |
|---|---|---|---|---|
| **1. Shared product identity** | "What this product is": brand, name, variant, pack size, unit, barcode(s), category, image | The Network (curated by Umova admins) | All eligible businesses; consumers if a seller opted in | `network_products` and children **[PROPOSED]** |
| **2. Seller's offer** | "On what terms I sell it": price, tiers, minimum, validity, areas, lead time, visibility | The seller | Per visibility rules (2.2) | `network_offers` **[IMPLEMENTED]** (+ new columns) |
| **3. Seller's private inventory and commercial records** | Cost, selling price, SKU, exact stock, supplier, sales history | The seller only | Only the seller | `lb_products`, `lb_inventory`, `lb_sale_items`... **[REFERENCED]** |
| *Link* | Offer to private product, and offer to shared product | System | n/a | `network_offers.product_id` (private, **[IMPLEMENTED]**, never returned to buyers), `network_offers.network_product_id` (shared, **[PROPOSED]**) |

**Hard rules.**
1. The shared product holds **no** seller-private data: no SKU, cost, price, stock, supplier or customer.
2. A seller cannot edit shared identity fields. They propose changes (4.8).
3. A seller's private `lb_products` row is never exposed, and its id is never returned to buyers (existing rule, kept).
4. Deleting or deactivating a private product does not delete the shared product; the offer simply stops being orderable (existing: offers need an active product).
5. A shared product may exist with zero offers.

## 4.2 Product identification

**Identity attributes** on `network_products` (all **[PROPOSED]**):

| Attribute | Rule |
|---|---|
| `id` (uuid) and `network_code` | Stable internal id, plus a human-readable code `NP-000123` from a sequence. Never reused |
| `brand_id` | FK to `network_brands`; `Generic / Unbranded` is a real brand row, not null |
| `name` | Canonical name **without** brand and without pack size (for example "Cooking Oil"), 2 to 160 chars |
| `variant` | Flavour, type, grade (for example "Vegetable", "Whole grain"), optional |
| `net_content_qty` and `net_content_unit_id` | Net content per sellable pack (for example 2 and `L`) |
| `pack_type` | `UNIT`, `CARTON`, `BALE`, `CRATE`, `SACK`, `OTHER` |
| `units_per_pack` | For multi-packs, the number of base units (1 for a single unit) |
| `base_product_id` | If this is a multi-pack of another network product (for example carton of 12 refers to the single 500 ml bottle), points to it; cost-per-base-unit comparison uses this |
| `category_id` | FK to the **global** category tree (`network_categories`, admin-managed), replacing free-text per-business categories (A.7.3-L) |
| `description`, `image_url` | Optional, admin-moderated |
| `status` | `PENDING_REVIEW`, `ACTIVE`, `REJECTED`, `MERGED`, `RETIRED` |
| `merged_into_id` | Set when `MERGED` |
| `created_by_tenant`, `created_at`, `reviewed_by`, `reviewed_at` | Provenance |

**What makes two products "the same":** same GTIN, **or** same brand + same canonical name + same variant + same net content + same pack type + same units per pack. Different pack sizes are **different** network products (a 2 L bottle and a 5 L jerrycan are not interchangeable offers); they can be related through `base_product_id` and compared per base unit.

## 4.3 Barcode matching

Barcodes live in `network_product_barcodes(barcode_normalised, barcode_raw, barcode_type, pack_quantity, is_gtin_valid, status, network_product_id)` **[PROPOSED]**. A barcode is unique among `ACTIVE` rows (partial unique index), so one barcode identifies at most one network product.

**Normalisation** (reuse the rules of `normalizeBarcode` / `isValidBarcode`, **[IMPLEMENTED]** in `utils/barcodeUtils.js`): trim, remove CR/LF/tab, length 3 to 48, characters `A-Z a-z 0-9 - _ .`. For all-digit codes of length 8, 12, 13 or 14, canonicalise to GTIN-14 by left zero padding (so UPC-A and EAN-13 of the same item match) and compute the check digit (`isValidEan13` logic generalised, **[TECH]**).

**Matching algorithm (publish time and bulk import):**

1. Normalise the seller's barcode (from `lb_products.barcode` and `lb_product_barcodes`, **[REFERENCED]**).
2. **Exact, valid GTIN, single active match** gives an automatic link, shown to the seller to confirm.
3. **Exact match, more than one candidate** cannot happen (unique index); a **conflicting claim** (same barcode proposed for a different identity) creates a `BARCODE_CONFLICT` review item (P0418) and blocks the proposal.
4. **No match:** run name, brand and size similarity (4.6) and offer up to 5 suggestions; if none fits, the seller **proposes a new product** with the barcode attached.
5. **Non-GTIN or invalid-checksum codes** (internal shelf labels, CODE-39) are stored for the seller's convenience but **never auto-link across sellers**: they are not globally unique (A.7.3-K). They always go to review.
6. **Carton and inner-pack barcodes** map to the pack-level product with `pack_quantity`; if only the unit exists, the seller can propose the carton product with `base_product_id`.

## 4.4 Brand

`network_brands(id, name, name_normalised, status, owner_note)` and `network_brand_aliases(alias_normalised, brand_id)`. Normalised means lower-case, accents and punctuation removed, common company suffixes stripped. A seller picks from existing brands (typeahead) or proposes a new one (`PENDING_REVIEW`). Merging brands follows the same admin and audit rules as product merging (4.7).

## 4.5 Packaging and unit of measurement

- **Global units** `network_units(code, name, dimension, to_base_factor)`: dimensions `MASS` (base g), `VOLUME` (base ml), `COUNT` (base piece), `LENGTH` (base mm), `AREA` (optional). Examples: `kg` (1000 g), `g` (1), `L` (1000 ml), `ml` (1), `pc` (1).
- A seller's private units (`lb_product_units`, **[REFERENCED]**, with `code` and `name`) are mapped to global units **by the seller at publish time**; the mapping is stored on the offer (`network_offers.sell_unit_id`, `units_per_sell_unit`) so "1 carton = 12 pieces" is explicit.
- **Cost per base unit** = unit price / (net content in base units × units per pack). Comparison and the grouped view use this to compare different pack sizes honestly (FR-CMP-5).
- Weight and volume per sellable pack (`unit_weight_kg`, `unit_volume_m3`) are optional on the **shared** product (default) and may be overridden on the offer; they feed the logistics engine (Section 5). A missing weight blocks delivery quoting for that line with a plain message ("This product has no weight yet; ask the supplier"), it does not guess.

## 4.6 Duplicate detection

Never automatic merge. Detection produces **review items**.

| Signal | Strength | Action |
|---|---|---|
| Same normalised GTIN on two proposals | Hard | Block creation; link to existing (or `BARCODE_CONFLICT` if the identity attributes disagree) |
| Same brand + normalised name + variant + net content + pack type | Strong | Block creation, suggest the existing product |
| Trigram similarity of `brand || name || variant` at or above 0.80 and same dimension content within 5 percent | Candidate | Allow creation as `PENDING_REVIEW`, queue `DUPLICATE_CANDIDATE` |
| Same image hash | Candidate (optional) | Queue |
| Same seller, two offers pointing at the same shared product | Rule | Block (one offer per seller per shared product per sell unit) |

Detection runs **synchronously on proposal** and **nightly** across `PENDING_REVIEW` and recently changed products (a database job, **[TECH]**). Extension `pg_trgm` is required **[REFERENCED: availability to be confirmed in precheck]**.

## 4.7 Product merging

Admin only (`network_admin_merge_products(source, target, reason)`), one transaction:

1. Lock both rows in id order (no deadlock between two admins).
2. Refuse if either is already `MERGED`, or if identity attributes contradict in ways the admin has not acknowledged (the function requires an explicit `p_force` with a reason for different net content).
3. Re-point `network_offers.network_product_id`, `network_product_barcodes`, `network_buyer_product_map`, price-history rows (history keeps the original product id in an `original_network_product_id` column) and open review items.
4. Resolve barcode conflicts: duplicate barcodes on the target are deduplicated (keep one row, mark the other `INACTIVE`).
5. Set the source `status = 'MERGED'`, `merged_into_id = target`.
6. Write `network_product_merges` with the full list of re-pointed ids, admin, reason and time, so an **unmerge** (`network_admin_unmerge_products`) can restore exactly those rows while no later conflicting change exists.
7. Write the platform audit row (Section 7.8). Orders are unaffected (they hold name snapshots); a seller sees a notice on affected offers.

## 4.8 Administrator review

| Queue item | Created when | Admin actions | Seller sees |
|---|---|---|---|
| `NEW_PRODUCT` | A seller proposes a product (default Option A, D2) | Approve, edit then approve, reject with reason, merge into existing, request information | "Under review"; offer orderable in business channel immediately under Option A, not shown to consumers until `ACTIVE` |
| `DUPLICATE_CANDIDATE` | Detection (4.6) | Merge, mark "not a duplicate", reject one | n/a |
| `BARCODE_CONFLICT` | Same barcode, different identity | Decide which identity owns the barcode; fix the other | "Barcode conflict, we are checking" |
| `CHANGE_REQUEST` | A seller proposes a correction (name, brand, size, image, category) | Apply, reject, partially apply | Decision with reason |
| `BRAND_PROPOSAL` | New brand | Approve, alias, reject | Same |

Review SLA target and backlog reporting are admin-dashboard items (Section 11.7). **[OWNER]** D2 decides Option A (seller creates, staff clean up) versus Option B (only admin-approved products can be linked). The schema supports both (Option B is a setting that makes the link function reject `PENDING_REVIEW` products).

## 4.9 Buyer-side mapping

When a buyer receives goods (2.13) each network line must map to one of the buyer's own `lb_products`. `network_buyer_product_map(buyer_tenant, network_product_id, buyer_product_id)` remembers the mapping, so the next order maps automatically. Creating an item "from this network product" copies **identity fields only** (name, brand, barcode, unit, category suggestion) into a new `lb_products` row owned by the buyer, using the same insert rules as `productService.create` (tenant id required, soft-delete semantics). It never copies seller prices, SKU or stock.

## 4.10 Migrating existing offers

phase36 offers have no shared product. After the catalogue migration a **backfill job** (dry-run first, report only) attempts barcode auto-linking for existing offers; the rest stay `network_product_id IS NULL` and appear in a seller worklist "Match these to the shared catalogue". Unlinked offers keep working in the business channel; they are excluded from consumer discovery and from grouped comparison.

---

# Section 5: Logistics pricing architecture

## 5.1 Principles

1. **Delivery price is not set by the seller.** It is computed from centrally administered data (vehicle category, rate per km, adjustments, policy) so that all businesses are priced by the same transparent rules. This supersedes the current seller-entered `delivery_fee` and `greatest()` logic (A.3-C), which stay readable for old orders only.
2. The server computes the price; the browser only displays it.
3. The price a buyer accepted is **stored as a snapshot** on the order and never recomputed later.
4. Rates are **data, not code**, effective-dated, auditable and changeable without a deployment. This is also what makes the legal review (5.13) workable: the framework can change without engineering work.
5. Collection (buyer picks up) is always allowed where the seller permits it and costs no delivery charge.

## 5.2 Prerequisite: platform administration

Central administration needs an identity outside any tenant. **None exists** (A.7.1). Phase 3A creates it (Section 7.7). Nothing in this section can be operated until then; rates would otherwise have to be loaded by SQL, which is not acceptable for production (**[OWNER]** D7).

## 5.3 Locations and road distance

- **Coordinates.** `network_business_locations(id, tenant_id, label, latitude, longitude, address_text, county, town, is_default, is_dispatch_point, geocode_source, verified_at)` **[PROPOSED]**. No such data exists today (A.3-B). A buyer's **delivery destination** per order is a saved location or a pin chosen at checkout, stored with the order snapshot.
- **How a business sets a location** is **[OWNER]** D5: map pin, typed address geocoded to a pin, or both. Recommended: pin required, address text optional (Kenyan addresses are often descriptive), pin confirmed on a map on the phone.
- **Road distance** is *verified road distance*, not straight-line. The provider is **[OWNER]** D5. The database cannot call external APIs, so distance is obtained by a **Supabase Edge Function** `network-road-distance` **[PROPOSED]** (the repo already has edge functions, `supabase/functions/*`, **[IMPLEMENTED]** pattern). It is called by the quote function's caller path, never from the browser with a provider key.
- **Caching.** `network_distance_cache(origin_geohash, dest_geohash, provider, road_km, duration_min, fetched_at, expires_at)`; geohash precision about 100 m; cache lifetime 90 days (**[TECH]**); a cache hit avoids provider cost and makes quotes repeatable.
- **Failure.** If the provider is unavailable and there is no cache entry, the quote function returns "delivery price unavailable right now" (never a guess). An admin-controlled fallback of `straight_line_km × road_factor` (default 1.3) may be enabled **per region**, and when used the quote is labelled "estimated distance" and flagged in the snapshot (`distance_source = 'ESTIMATE'`). **[OWNER]** D5 decides whether the fallback is allowed at all.
- **Privacy.** Exact seller coordinates are never shown to buyers or consumers; only the area (town/county) and, for retailers who chose to list publicly, the public address they entered.

## 5.4 Vehicle categories (centrally administered)

`network_vehicle_categories` **[PROPOSED]**: `id, code, name, description, max_weight_kg, max_volume_m3, max_stops, is_active, sort_order`. Example categories (illustrative, **not** proposed values): motorbike, three-wheeler, light pickup, small truck, medium truck, large truck. Only admins write (`network_admin_*` functions). A category cannot be deleted once any quote references it; it is deactivated.

## 5.5 Rates per kilometre and effective dates

`network_vehicle_rates(id, vehicle_category_id, region_id NULL, rate_per_km, base_fee, min_charge, currency, effective_from, effective_to, created_by, created_at, superseded_by)` **[PROPOSED]**.

- **Effective dating.** The rate in force on the **quote date** is the row with `effective_from <= date < coalesce(effective_to, infinity)` for that category (and region if regional rates are used). Rows for one category/region must not overlap (database exclusion constraint on a date range; needs `btree_gist`, **[REFERENCED: confirm availability]**, otherwise a validation trigger).
- **Rates are never edited in place.** A change inserts a new row with a future `effective_from` and closes the old row; history is kept for audit and for explaining old orders.
- A quote stores the exact `vehicle_rate_id` it used.
- Currency is KES only in this blueprint.

## 5.6 Weight and volume adjustments, and other adjustments

`network_delivery_adjustments(id, code, name, adjust_type PERCENT|FIXED, amount, condition_type, condition_value jsonb, applies_to_category_id NULL, effective_from, effective_to, is_active)` **[PROPOSED]**. Supported condition types:

| Condition | Meaning | Example (illustrative) |
|---|---|---|
| `REMOTE_AREA` | Destination county/town in an admin-maintained list | +15 percent |
| `HEAVY_LOAD` | Load factor (weight over vehicle capacity) at or above a threshold | +10 percent at or above 0.85 |
| `BULKY_LOAD` | Volume factor at or above a threshold | +8 percent at or above 0.9 |
| `OFF_HOURS` | Requested delivery window outside normal hours | fixed amount |
| `WAITING_TIME` | Pre-agreed unloading wait beyond a free allowance | fixed per 30 min (applied only if recorded on the shipment) |
| `TOLL_OR_FERRY` | Known toll/ferry on the route | fixed pass-through |

PERCENT adjustments **add together** (not compound) and apply to the base trip subtotal; FIXED adjustments are added after. All matched adjustments appear as separate lines in the quote.

## 5.7 Delivery policies

`network_delivery_policies` **[PROPOSED]** (admin) define system-wide behaviour: `trip_mode` (`ONE_WAY_BILLED` or `ROUND_TRIP`), `return_factor` (for example 1.0 means the return leg is billed in full, 0.5 half), `max_vehicles_per_order`, `quote_validity_minutes`, `default_pickup_allowed`, `min_goods_value_for_delivery` (optional), `rounding` (`ROUND_HALF_UP` to 2 dp).

Sellers choose only what the platform allows, in `network_offers` / profile: **collection allowed**, **delivery areas** (existing `delivery_areas` text array, **[IMPLEMENTED]**, to become structured), **normal lead time** (existing `delivery_days`), **dispatch location**, and an optional **free-delivery threshold** (the seller absorbs the cost; the buyer sees "Delivery: free (supplier pays)" and the true delivery cost is still recorded for supplier reporting). Sellers cannot change rates, adjustments or the policy.

## 5.8 The delivery quote and landed-cost formulas

**Inputs:** origin dispatch location `O`, destination `D`, quote date `T`, order lines with quantity `q_i`, price after tier `p_i`, unit weight `w_i` (kg) and unit volume `v_i` (m³), delivery method.

**Step 1: goods.**
`goods_i = round2(p_i × q_i)`  where `p_i` = applicable tier or contract price (2.6)
`goods = Σ goods_i`

**Step 2: load.**
`W = Σ (w_i × q_i)` kg, `V = Σ (v_i × q_i)` m³. If any `w_i` or `v_i` is missing the quote fails with the plain message in 4.5.

**Step 3: road distance.** `R` = one-way road km from `O` to `D` (5.3).

**Step 4: vehicle choice.** For each active category `c` with a rate effective on `T`:
`n_c = ceil( max( W / max_weight_c , V / max_volume_c ) )`
Feasible if `n_c <= max_vehicles_per_order`. If the seller restricted allowed categories, use only those.

**Step 5: trip cost per vehicle.**
`K = R × trip_factor`  where `trip_factor = 1` for `ONE_WAY_BILLED`, and `1 + return_factor` for `ROUND_TRIP`
`trip_subtotal_c = max( min_charge_c , base_fee_c + rate_per_km_c × K )`
`pct = Σ PERCENT adjustments that match`   `fixed = Σ FIXED adjustments that match`
`trip_cost_c = round2( trip_subtotal_c × (1 + pct/100) + fixed )`

**Step 6: delivery cost and category.**
`delivery_gross_c = n_c × trip_cost_c`; choose the category with the **lowest** `delivery_gross_c`; on a tie, the smaller vehicle.
If method is `COLLECTION`: `delivery = 0`, no vehicle, reason "Collection".

**Step 7: free-delivery policy.** If the seller's free-delivery threshold is set and `goods >= threshold`: `delivery_charged = 0`, `delivery_borne_by_seller = delivery_gross`. Otherwise `delivery_charged = delivery_gross`.

**Step 8: additional charges.** Taxes and levies applicable to goods or delivery are **[LEGAL]** (D18) and are shown as separate labelled lines when configured. Platform fees are **not** included unless a recorded agreement makes the buyer liable (D13); when included, labelled "Network fee".

**Step 9: landed cost.**
`landed_total = goods + delivery_charged + additional_charges`
`landed_per_unit = landed_total / Σ q_i`  (and per base unit for comparison, 4.5)

**Rounding.** All money values are computed at full numeric precision and rounded half up to 2 decimals at the stated points (`goods_i`, `trip_cost_c`, each allocation). Allocations that must sum to a total are reconciled by the largest-remainder method so the shares always add to the total to the cent.

**Quote record.** `network_delivery_quotes` **[PROPOSED]** stores: buyer, origin/destination, `road_km`, `distance_source`, vehicle category and count, `vehicle_rate_id`, matched adjustment ids, `load_kg`, `load_m3`, line prices, every component above, `landed_total`, `expires_at`, and a hash. `network_submit_order` accepts a `quote_id`, re-verifies that nothing relevant changed (offer prices, rate effective dates, stock) or that the quote is within `expires_at`, and raises **P0414** (expired or changed) or **P0410** (total differs) otherwise.

## 5.9 Consolidated delivery allocation

A **consolidated shipment** carries goods for several orders (same buyer, several buyers on one route, or several sellers through one depot) on one vehicle trip. `network_shipments` + `network_shipment_stops` (ordered `PICKUP` and `DROP` stops with coordinates) + `network_shipment_allocations`.

**Route and cost.** Route distance `K_route` = sum of road legs between ordered stops, plus the return leg if `ROUND_TRIP`. Vehicle and cost use Step 4 to 6 on the **combined** load and `K_route`, producing `route_cost`.

**Allocation to orders (default method).** Let `s` = per-stop fee from the policy (default a small admin value, may be 0), `N` = number of drop stops.
`fixed_part = N × s`   `variable_part = route_cost − fixed_part`
`load_share_i = a × (W_i / W) + (1 − a) × (V_i / V)`   with `a = 0.5` by default (admin parameter), so shares sum to 1
`allocation_i = s + variable_part × load_share_i`, rounded by largest remainder so `Σ allocation_i = route_cost` exactly.
Optional method `DISTANCE_WEIGHTED`: replace `load_share_i` by `(W_i × d_i) / Σ(W_j × d_j)` where `d_i` is the cumulative route distance to stop `i`. The method used is stored on the shipment.

**What the buyer pays.** The amount shown and accepted at order time (the quote) is final for that buyer: **a buyer is never charged more than they accepted** because the route later changed. If the final allocation is lower, the difference is shown to the buyer as a credit line only if the policy `pass_through_savings` is on (default off, **[OWNER]** D16); otherwise the supplier keeps it. The allocation is always recorded for reporting and dispute evidence.

**Consolidation offered to buyers.** Before confirmation, if the system can see another order on a shared route within a configurable time window, it may show "Delivery can be shared; estimated delivery cost KES X instead of Y". This is only an estimate until a shipment exists; the quote that is accepted is the one that binds. Multi-seller consolidation needs a defined depot or pickup-chain model and a fleet/carrier decision (D16); the data model supports it, the first release limits consolidation to **one seller** (Phase 4B), with multi-seller as a follow-up.

## 5.10 Worked examples

**All figures below are illustrative arithmetic only. They are not proposed rates.** Real rates are entered by administrators.

*Example A: single order, single vehicle.*
Seller to buyer road distance `R = 18.4 km`, policy `ROUND_TRIP`, `return_factor = 1.0` so `K = 18.4 × 2 = 36.8`. Light pickup: capacity 1,000 kg and 3 m³, `base_fee = 300`, `rate_per_km = 45`, `min_charge = 800`. Order: 40 units, base price 260, tier from 30 units at 250, so `p = 250`; load 600 kg, 1.8 m³.
Goods = 40 × 250 = **10,000.00**. `n = ceil(max(600/1000, 1.8/3)) = ceil(0.6) = 1`. `trip_subtotal = max(800, 300 + 45 × 36.8) = max(800, 1,956) = 1,956`. No adjustments match (load factor 0.6 under any heavy-load threshold; destination not remote). `trip_cost = 1,956.00`.
Delivery = **1,956.00**. **Landed total = 11,956.00.** Per unit = 298.90.

*Example B: vehicle selection.*
Same distance, load 2,300 kg and 5 m³. Light pickup: `n = ceil(max(2.3, 1.667)) = 3`, cost 3 × 1,956 = 5,868. Small truck (capacity 3,000 kg, 12 m³, `base_fee = 900`, `rate = 85`, `min_charge = 2,500`): `n = ceil(max(0.767, 0.417)) = 1`; `trip_subtotal = max(2,500, 900 + 85 × 36.8) = max(2,500, 4,028) = 4,028`. Choose the **small truck at 4,028.00** (lowest).

*Example C: remote area adjustment.*
Example A with the destination in a configured remote area (+15 percent): `trip_cost = round2(1,956 × 1.15) = 2,249.40`. Landed total = 10,000 + 2,249.40 = **12,249.40**. The quote shows "Remote area adjustment: +293.40" as its own line.

*Example D: consolidated allocation.*
Small truck, one depot, three drop stops. Legs: depot to B 12 km, B to C 5 km, C to D 9 km, return D to depot 20 km, so `K_route = 46 km`. `route_cost = max(2,500, 900 + 85 × 46) = max(2,500, 4,810) = 4,810.00`. Stop fee `s = 150`, `N = 3`: `fixed_part = 450`, `variable_part = 4,360`.
Loads: B 400 kg / 1.0 m³, C 900 kg / 3.0 m³, D 700 kg / 2.0 m³ (totals 2,000 kg / 6.0 m³), `a = 0.5`.
`share_B = 0.5×0.20 + 0.5×0.1667 = 0.1833`; `share_C = 0.5×0.45 + 0.5×0.50 = 0.4750`; `share_D = 0.5×0.35 + 0.5×0.3333 = 0.3417` (sum 1.0000).
Allocation: B = 150 + 4,360×0.1833 = **949.33**; C = 150 + 4,360×0.4750 = **2,221.00**; D = 150 + 4,360×0.3417 = **1,639.67**. Sum = 4,810.00 exactly.

*Example E: free-delivery policy.*
Seller offers free delivery above goods value 15,000. Order goods 18,000, delivery gross 1,956: buyer sees "Delivery: free (supplier pays)", landed total 18,000.00; supplier report records delivery cost borne 1,956.00.

## 5.11 Validation rules

- Rate rows: `rate_per_km >= 0`, `base_fee >= 0`, `min_charge >= 0`, `effective_to` after `effective_from`, no overlap for the same category and region.
- Vehicle: `max_weight_kg > 0`, `max_volume_m3 > 0`.
- Adjustment percent between 0 and 100; fixed amount 0 or more; condition values valid.
- Distance: `R > 0` and not above a sanity limit (default 1,500 km, **[TECH]**), otherwise "delivery not available".
- Delivery needs both coordinates; collection does not.
- A quote cannot be used by another buyer, and cannot be used after `expires_at`.
- Every admin change to categories, rates, adjustments or policies is written to the platform audit table with before and after values.

## 5.12 Display requirement: complete cost before confirmation

This is a **hard requirement**, enforced in both the screen and the server:

1. Wherever a price is shown with a delivery destination known (search, compare, basket), show goods, delivery and landed total as separate lines.
2. The **order confirmation screen** shows, per supplier and in total: goods (with tier applied), delivery (or "Collection" or "Free, supplier pays" with the reason), additional charges, **total landed cost**, delivery window, and the quote expiry time. The primary button is disabled until the buyer acknowledges the total.
3. The server refuses an order submission without a valid `quote_id` for delivery orders (P0414), and refuses any total mismatch (P0410). There is no code path that creates a delivery order without a stored quote.
4. The same breakdown appears on the order detail for both sides, from the stored snapshot.

## 5.13 Legal and regulatory gate

Per the original instructions, the pricing framework (centrally administered rates for distributors) needs review under Kenyan competition and consumer-protection law **before it goes live**. **[LEGAL]** I cannot give that review. The design supports it by keeping every rate, adjustment and policy as dated, audited data. Go-live of Phase 4 is gated on an owner-recorded decision that the review is complete (D18). Whether delivery is a regulated transport or courier service, and any tax treatment of delivery charges, are part of the same review.

---

# Section 6: Order lifecycle and tracking

## 6.1 Separate state machines

The audit requires order, shipment, invoice and payment status to be separate. Today `network_orders` already has separate `invoice_status` and `payment_status` columns that nothing writes (**[IMPLEMENTED]** structure). This blueprint makes the separation complete:

| State machine | Answers | Stored on | Written by | Never written by |
|---|---|---|---|---|
| **Order status** | Where is the *commercial agreement and fulfilment quantity* | `network_orders.status` | order functions (submit, approve, confirm, reject, cancel, dispatch quantities, receive) | shipment milestone updates, payment functions |
| **Shipment status** | Where is the *physical delivery* | `network_shipments.status` (per shipment) | shipment functions (seller) | order functions, payment functions |
| **Invoice status** | Has a *tax/commercial invoice* been issued | `network_orders.invoice_status` | invoice functions | shipment, receiving, payment functions |
| **Payment status** | How much of the invoice has been *paid* | `network_orders.payment_status` (derived) | payment functions only | order, shipment, invoice functions |
| **Dispute status** | Is a *problem* open and where | `network_disputes.status` (per dispute) | dispute functions | everything else |
| **Reservation status** | Is stock held for this order | `network_reservations.status` (existing: `ACTIVE`, `RELEASED`, `CONSUMED`) | confirm, cancel, dispatch | browser |

A shipment being `DELIVERED` never means the order is `RECEIVED`, and an invoice being issued never means payment was made. Tests in Section 13 assert each independence.

## 6.2 The buyer-facing timeline (10 steps plus exceptions)

The original audit referred to "11 milestones" but did not list them (A.7.4-C5). This blueprint proposes the following **timeline**, a *projection* of the order, shipment and dispute data, not a new status column. **[OWNER]** D3 confirms or replaces it.

| Step | Label (buyer wording / seller wording) | Derived from |
|---|---|---|
| 0 | Waiting for approval | order `PENDING_APPROVAL` (only if an approval rule applied) |
| 1 | Placed / Order received | order created (`submitted_at`) |
| 2 | Confirmed | order `CONFIRMED` (`confirmed_at`) |
| 3 | Being prepared / Preparing | order `PREPARING` |
| 4 | Dispatched / Sent | first shipment `DISPATCHED` (`first_dispatched_at`) |
| 5 | In transit | shipment `IN_TRANSIT` |
| 6 | Arrived | shipment `ARRIVED` |
| 7 | Out for delivery | shipment `OUT_FOR_DELIVERY` |
| 8 | Delivered | shipment `DELIVERED` |
| 9 | Received | order `RECEIVED` or `PARTIALLY_RECEIVED` (buyer confirmed quantities) |
| 10 | Completed | order `COMPLETED` |
| exception | Cancelled, Rejected, Problem reported, Delivery failed | order `CANCELLED` / `REJECTED`; `has_open_dispute`; shipment `FAILED_DELIVERY` |

Screens use the existing simple wording style (`STATUS` in `networkHelpers.js`). With several shipments per order the timeline shows the **furthest** step reached and lists each shipment beneath. The existing 5-step bar (`PROGRESS_STEPS`) is replaced by this timeline for orders created after the lifecycle migration; the old bar logic stays for old rows.

## 6.3 Order statuses

`network_orders.status` (CHECK constraint extended additively; existing values keep their meaning; **[IMPLEMENTED]** values marked):

| Status | Meaning | Responsible party | Timestamp column |
|---|---|---|---|
| `PENDING_APPROVAL` (new) | Buyer-side approval required before the supplier sees it | Buyer approver | `submitted_at` |
| `AWAITING_CONFIRMATION` (exists) | Sent to supplier, no answer yet | Supplier | `sent_at` (new, equals `created_at` today) |
| `CONFIRMED` (exists) | Supplier accepted all or part; stock reserved | Supplier | `confirmed_at` |
| `PREPARING` (exists) | Supplier is picking and packing | Supplier | `preparing_at` |
| `DISPATCHED` (exists) | At least one quantity dispatched; nothing received yet | Supplier | `first_dispatched_at`, `last_dispatched_at` |
| `PARTIALLY_RECEIVED` (exists, currently unreachable) | Some, not all, effective quantity received | Buyer | `first_received_at` |
| `RECEIVED` (exists) | All effective quantity received (see 6.4 rule) | Buyer | `received_at` |
| `COMPLETED` (new) | Received, no open dispute, closed | System or buyer | `completed_at` |
| `CANCELLED` (exists) | Stopped before goods left, or buyer-withdrawn | Buyer or Supplier (`cancelled_by`) | `cancelled_at` |
| `REJECTED` (new) | Supplier declined an order awaiting confirmation. Existing rejected orders remain `CANCELLED` with `cancelled_by = 'SUPPLIER'`; only new rejections write `REJECTED` | Supplier | `cancelled_at` |
| `DISPUTED` (exists) | **Legacy.** New orders do not use this value; they carry the flag `has_open_dispute` (6.7). Kept in the CHECK for old rows | Buyer | n/a |

**Partial states are quantities, not statuses** (audit finding D). "Partly confirmed", "partly dispatched", "short" are derived labels from the per-line quantities `qty_ordered`, `qty_confirmed`, `qty_cancelled` (new), `qty_dispatched`, `qty_received` (existing except `qty_cancelled`).

## 6.4 Permitted transitions

All transitions run inside server functions that lock the order row (`_net_order_for_update`, **[IMPLEMENTED]**), check the actor's side and permission, validate the source status (P0413 on violation), write the event, and are safe to repeat.

| From | To | Who | Permission today / proposed | Function | Conditions and side effects |
|---|---|---|---|---|---|
| (new) | `PENDING_APPROVAL` | Buyer | `purchases.create` | `network_submit_order` / `network_checkout` | Approval rule matched; no supplier visibility, no reservation |
| (new) | `AWAITING_CONFIRMATION` | Buyer | `purchases.create` (exists) | `network_submit_order` (exists) | Quote valid; buyer PO mirror created (Phase 6) |
| `PENDING_APPROVAL` | `AWAITING_CONFIRMATION` | Buyer approver | `purchases.approve` (proposed) | `network_approve_order` | Re-quote check (FR-APR-5) |
| `PENDING_APPROVAL` | `CANCELLED` | Buyer approver or requester | as above or `purchases.create` | `network_cancel_order` / `network_reject_approval` | Reason required for the approver |
| `AWAITING_CONFIRMATION` | `CONFIRMED` | Supplier | `sales.create` (exists) | `network_confirm_order` (exists) | Reserve under row lock; per-line confirm 0..ordered; at least one line above 0 |
| `AWAITING_CONFIRMATION` | `REJECTED` (legacy: `CANCELLED`) | Supplier | `sales.create` | `network_reject_order` (exists) | Reason required |
| `AWAITING_CONFIRMATION` | `CANCELLED` | Buyer | `purchases.create` | `network_cancel_order` (exists) | No reservations exist yet |
| `AWAITING_CONFIRMATION` | `CANCELLED` | System | none (job) | `network_expire_unanswered` (proposed) | After the supplier-response window (default 3 days, **[TECH]**); event actor `SYSTEM` |
| `CONFIRMED` | `PREPARING` | Supplier | `sales.create` | `network_mark_preparing` (exists) | Idempotent |
| `CONFIRMED` / `PREPARING` | `CANCELLED` | Buyer or Supplier | `purchases.create` / `sales.create` | `network_cancel_order` (exists) | Releases reservations; supplier must give a reason; blocked once anything is dispatched |
| `CONFIRMED` / `PREPARING` | `DISPATCHED` | Supplier | `sales.create` | `network_dispatch_order` (exists, extended) | Quantity per line not above confirmed minus dispatched; creates shipment; Phase 6: sale mirror and stock-out |
| `DISPATCHED` | `DISPATCHED` | Supplier | `sales.create` | `network_dispatch_order` | Further partial dispatch (existing) |
| `DISPATCHED` / `PARTIALLY_RECEIVED` | `PARTIALLY_RECEIVED` or `RECEIVED` | Buyer | `inventory.receive` | `network_receive_order` (proposed) | **Computed** from quantities (rule below) |
| `PARTIALLY_RECEIVED` | `DISPATCHED`? | n/a | n/a | n/a | **Not a transition.** If the supplier dispatches more after a partial receipt, the status is **recomputed** by the rule below; it never regresses by clerk action |
| `RECEIVED` | `COMPLETED` | System or buyer | `purchases.create` | `network_complete_order` (proposed) | No open dispute; closure rule (D4, D11) |
| any open state before `COMPLETED` | dispute flag set | Buyer (and supplier for supplier-side claims) | `purchases.create` / `sales.create` | `network_open_dispute` (proposed) | Does not change fulfilment status |

**Status recomputation rule (single source of truth)** `_net_recompute_status(order)` [PROPOSED]. Let `eff_i = qty_confirmed_i − qty_cancelled_i`.
1. If the order was cancelled or rejected before any dispatch, the status stays `CANCELLED` or `REJECTED`.
2. If `Σ qty_received ≥ Σ eff_i` and `Σ eff_i > 0`, status is `RECEIVED` (or stays `COMPLETED` if already completed).
3. Else if `Σ qty_received > 0`, status is `PARTIALLY_RECEIVED`.
4. Else if `Σ qty_dispatched > 0`, status is `DISPATCHED`.
5. Else the supplier-set status (`CONFIRMED` or `PREPARING`) stands.
No function sets `DISPATCHED`, `PARTIALLY_RECEIVED` or `RECEIVED` directly; they call the recompute. This prevents illegal combinations (for example `RECEIVED` with quantities outstanding).

**Invariants (database CHECKs and function tests).** `qty_confirmed <= qty_ordered`; `qty_cancelled <= qty_confirmed − qty_dispatched`; `qty_dispatched <= qty_confirmed − qty_cancelled`; `qty_received <= qty_dispatched` (`qty_confirmed <= qty_ordered` and `qty_received <= qty_dispatched` already exist as CHECKs, **[IMPLEMENTED]**; the existing `qty_dispatched <= qty_confirmed` is tightened to subtract `qty_cancelled`; the `qty_cancelled` rule is new).

## 6.5 Shipment statuses and transitions

`network_shipments.status` **[PROPOSED]**; only the seller side (permission `sales.create`) moves it, except `DELIVERED` can also be recorded from the buyer's receiving screen as an acknowledgement note (it does not change the shipment itself).

| From | To | Notes |
|---|---|---|
| `PLANNED` | `DISPATCHED` | Created with the dispatch (goods left); a shipment is normally created at dispatch, `PLANNED` is for consolidation planning |
| `PLANNED` | `CANCELLED` | Before goods leave |
| `DISPATCHED` | `IN_TRANSIT`, `ARRIVED`, `OUT_FOR_DELIVERY`, `DELIVERED` | Forward only; the seller may skip steps the route does not have |
| `IN_TRANSIT` | `ARRIVED`, `OUT_FOR_DELIVERY`, `DELIVERED` | |
| `ARRIVED` | `OUT_FOR_DELIVERY`, `DELIVERED` | |
| `OUT_FOR_DELIVERY` | `DELIVERED`, `FAILED_DELIVERY` | |
| `FAILED_DELIVERY` | `OUT_FOR_DELIVERY` (retry), `RETURNED` | Reason required; third failure flags to admin |
| `RETURNED` | (end) | Goods returned to seller; Phase 6 reverses the stock-out via the existing reversal path |
| `DELIVERED` | (end) | |

`delayed` is a **flag with a note and a new expected date**, not a status. Each change appends a row to `network_shipment_events` (immutable).

## 6.6 Invoice and payment statuses

`invoice_status` (CHECK to be added; today unconstrained text defaulting to `NOT_INVOICED`): `NOT_INVOICED` → `INVOICED` → `PARTIALLY_CREDITED` | `CREDITED`; `INVOICED` → `VOID` (only before any confirmed payment). Written by `network_issue_invoice`, `network_issue_credit_note` (proposed). Timing of invoice issue (at dispatch versus at delivery versus manual) is **[OWNER]** D4; the default is **at dispatch for the dispatched quantity** because that is when stock leaves.

`payment_status` (CHECK to be added; default `UNPAID`): derived from `network_order_payments` (confirmed) against the net invoiced amount (invoice minus credit notes): `UNPAID` (confirmed paid = 0), `PARTIALLY_PAID`, `PAID`, `OVERPAID`, `REFUNDED`. Recomputed by `_net_recompute_payment(order)` whenever a payment or credit note changes. No other function writes it.

## 6.7 Disputes

`network_disputes.status` **[PROPOSED]**: `OPEN` (buyer raised; waiting for supplier) → `SUPPLIER_RESPONDED` → `AGREED` (both accept the proposed resolution) → `RESOLVED` (adjustments posted) → `CLOSED`; or `OPEN`/`SUPPLIER_RESPONDED` → `ESCALATED` → `UNDER_REVIEW` (admin) → `RESOLVED` → `CLOSED`; or `WITHDRAWN` by the raiser. Opening a dispute sets `network_orders.has_open_dispute = true` (and `open_dispute_count`); closing the last one clears it. Fulfilment and receiving of undisputed quantity continue (FR-DSP-6). `COMPLETED` is blocked while any dispute is open.

## 6.8 Timestamps, events and immutability

- Every status-changing function sets the matching timestamp column (6.3) **and** appends a `network_order_events` row (**[IMPLEMENTED]** pattern via `_net_event`). Events gain `note text`, `actor_role` (`BUYER`, `SUPPLIER`, `ADMIN`, `SYSTEM`) and `related_id` (shipment, dispute or document) columns **[PROPOSED]**.
- **Events are immutable.** A trigger raises on `UPDATE`, `DELETE` and `TRUNCATE` of `network_order_events`, `network_shipment_events`, `network_dispute_messages` and `network_audit_log` (today only convention, A.2 §7). The `ON DELETE CASCADE` from `network_orders` is replaced by `RESTRICT` for events (orders are never hard-deleted).
- The buyer and seller views expose event `detail` per event type through an explicit allow-list (extends today's three-event rule in `network_get_order`); reservation counts and other internals stay hidden (**[IMPLEMENTED]**: `detail - 'reservations_released'`).

## 6.9 Partial fulfilment, partial receiving, cancellation, completion

**Partial confirmation.** The supplier may confirm less than ordered per line (**[IMPLEMENTED]**). For each short line the supplier chooses **ship later** (the remainder stays reserved only if stock exists, otherwise it is simply not reserved and "to follow") or **cancel remainder** (`qty_cancelled` set; nothing reserved). The buyer sees both quantities and the reason. Totals recompute on confirmed quantities (**[IMPLEMENTED]**: `subtotal = Σ qty_confirmed × unit_price`); the delivery cost stays as quoted unless the quote policy says delivery is re-priced for materially reduced loads (**[OWNER]** D16, default: it stays as quoted, the buyer is never charged more).

**Partial dispatch.** Several dispatches add up and never exceed effective confirmed quantity (**[IMPLEMENTED]**). Each dispatch creates its own shipment and, in Phase 6, its own sale mirror for the dispatched quantity.

**Partial receiving.** Several receipts add up per line; each is its own GRN on the buyer side (Section 8.4).

**Cancellation matrix.**

| Stage | Buyer may cancel | Supplier may cancel | Effects |
|---|---|---|---|
| `PENDING_APPROVAL` | yes | n/a | Nothing reserved; withdraw |
| `AWAITING_CONFIRMATION` | yes | reject | Buyer PO mirror cancelled |
| `CONFIRMED`, `PREPARING` (nothing dispatched) | yes | yes, with reason | Reservations released (**[IMPLEMENTED]**); buyer PO mirror cancelled |
| After any dispatch | cancel the **undispatched remainder** only (proposed) | cancel remainder only | Dispatched goods follow receiving, return or dispute |
| After receipt | no | no | Use dispute, credit note or return |

**Completion.** `COMPLETED` when status is `RECEIVED`, no dispute is open, and either the buyer closes the order or the dispute window after final receipt has passed (default 7 days, **[OWNER]** D11). Payment need not be settled for completion (credit terms exist); `payment_status` is tracked independently.

**Supplier suspended mid-order.** New orders are blocked. Existing orders may continue to a safe end (confirmed and dispatched ones finish; `AWAITING_CONFIRMATION` ones are cancelled by the system with reason "supplier unavailable").

## 6.10 Responsibility summary

| Event | Buyer | Supplier | Admin | System |
|---|---|---|---|---|
| Submit, approve, cancel pre-dispatch | R | | | |
| Confirm, reject, prepare | | R | | auto-expiry |
| Dispatch, shipment milestones, POD | | R | | |
| Receive, report discrepancy | R | | | |
| Issue invoice | | R | | |
| Record payment | R (claims) | R (confirms) | | |
| Open dispute | R | R (supplier claims, later) | | |
| Respond to dispute | | R | | |
| Resolve escalated dispute | | | R | |
| Complete order | R | | | auto |

## 6.11 Compatibility with existing code

Extending statuses is additive (audit finding D): the CHECK is replaced (`network_orders_status_check` is the default name for an inline column CHECK; **confirm the actual name on the database** before the migration). In the app, `STATUS`, `STEP_AT`, `PROGRESS_STEPS` and `progressFor` in `utils/networkHelpers.js`, `OrderDetail.jsx`, `NetworkOrdersPage.jsx`, `NetworkWorkspace.jsx` (which hard-codes `RECEIVED`/`CANCELLED` as closed states) and `tests/network_helpers.test.mjs` change together with the migration. Existing function names and their current behaviour for existing statuses stay.

---

# Section 7: Database and technical architecture

All objects here are **[PROPOSED]** unless marked. No migration is to be run as part of this documentation exercise.

## 7.1 What is reused

| Existing infrastructure | Status | How it is reused |
|---|---|---|
| `get_current_tenant_id()` | **[REFERENCED]** | Every function takes the tenant from it (via `_net_me()`, **[IMPLEMENTED]**) |
| `pos_require(...)`, `is_pos_session()`, `pos_has_permission()` | **[IMPLEMENTED]** phase28 | Permission checks in every function (with the non-POS-session caveat A.7.3-I) |
| `_pos_claim_op` / `_pos_finish_op`, `pos_client_ops` | **[IMPLEMENTED]** phase35 | Idempotency for every money- or stock-affecting and creation function |
| `_net_me`, `_net_staff`, `_net_connected`, `_net_wh`, `_net_available`, `_net_event`, `_net_audit`, `_net_release`, `_net_order_for_update` | **[IMPLEMENTED]** phase36 | Reused unchanged where possible; `_net_available` is extended in Phase 6 |
| `pos_audit_log` | **[REFERENCED]** | Business-side audit of network actions (via `_net_audit`, **[IMPLEMENTED]**) |
| `pos_apply_stock_adjustment` pattern (advisory lock + row lock + movement) | **[IMPLEMENTED]** phase35 | Template for the server-side stock functions in Phase 6 |
| `post_grn_to_supplier_balance`, `record_supplier_payment`, `record_customer_payment` | **[REFERENCED]** | Called from the new server functions, not reimplemented |
| `generate_sale_number()` and sequences | **[IMPLEMENTED]** phase47 (+ new sequences for PO and GRN numbers) | Server-side numbering, replacing count-based browser numbering for network-created documents |
| Supabase Edge Functions (`supabase/functions/*`) | **[IMPLEMENTED]** (folder names seen; bodies not reviewed) | Road distance, scheduled jobs, notifications |
| Communication engine (`comm-send`, `comm-dispatch`, phase50/51) | **[IMPLEMENTED]** (existence only; not reviewed) | Candidate for order and shipment notifications; confirm its API before relying on it |
| `CardKit`, `Sheet`, `networkKit`, `WorkspaceKit` | **[IMPLEMENTED]** | UI (Section 11) |

## 7.2 Conventions

- Migrations `phase55` onward, additive and re-runnable (`IF NOT EXISTS`, `CREATE OR REPLACE`), each with `schema/tests/phaseNN_scenarios.sql`, `_stubs.sql`, `_run.sh` following phase36, plus a rollback note in the header.
- Every new table: `ENABLE ROW LEVEL SECURITY`, `REVOKE ALL FROM PUBLIC, anon, authenticated`, **no policies, no grants** (the phase36 lock pattern); access only through functions. This is deliberate: it removes a whole class of policy mistakes.
- Every function: `SECURITY DEFINER SET search_path = public, pg_temp`; internal helpers `REVOKE`d from everyone; public functions granted to `authenticated` only (and `network_public_*` to `anon` as well, 10.8).
- Money: `numeric`, KES, rounded as in 5.8. Quantities: `numeric`. Timestamps: `timestamptz`. Business days in Africa/Nairobi where a calendar day matters.
- IDs: `uuid` primary keys with `gen_random_uuid()`; human references from sequences.

## 7.3 Proposed tables

### Catalogue (Phase 2)

| Table | Purpose | Key columns | Relationships |
|---|---|---|---|
| `network_categories` | Global category tree | `id, parent_id, name, slug, sort_order, status` | self-parent |
| `network_brands`, `network_brand_aliases` | Brand identity | `name, name_normalised, status` | alias to brand |
| `network_units` | Global units | `code, name, dimension, to_base_factor` | |
| `network_products` | Shared identity (4.2) | see 4.2 | brand, category, unit, `base_product_id`, `merged_into_id` |
| `network_product_barcodes` | Barcodes | `barcode_normalised, barcode_type, pack_quantity, is_gtin_valid, status` | to product; partial unique on active barcode |
| `network_catalogue_reviews` | Admin review queue | `kind, status, product_id, related_product_id, payload jsonb, raised_by_tenant, resolved_by` | |
| `network_product_merges` | Merge audit and undo data | `source_id, target_id, repointed jsonb, admin, reason, undone_at` | |
| `network_buyer_product_map` | Buyer's own product per shared product | `buyer_tenant, network_product_id, buyer_product_id` | PK on first two |

### Offers and pricing (Phases 2 to 3)

| Table | Purpose | Notes |
|---|---|---|
| `network_offers` (**[IMPLEMENTED]**, altered, 7.4) | Offer | existing unique `(tenant_id, product_id)` kept |
| `network_offer_buyer_prices` (**[IMPLEMENTED]**) | Contract prices | unchanged |
| `network_offer_price_breaks` | Tiers (2.6) | `offer_id, min_qty, unit_price, valid_from, valid_until` |
| `network_offer_price_history` | Append-only price log (2.21) | trigger-fed |

### Profiles, verification, administration (Phase 3A)

| Table | Purpose | Key columns |
|---|---|---|
| `network_business_profiles` | One per tenant | `tenant_id PK, display_name, description, logo_url, business_types text[], trade_roles text[], participation_status (ACTIVE, SUSPENDED, LEFT), verification_status, public_listing, contact_visibility jsonb, opening_hours jsonb` |
| `network_business_locations` | Locations (5.3) | see 5.3 |
| `network_verifications` | Verification cases | `tenant_id, status, submitted_at, reviewed_by, decision_reason, expires_at, documents jsonb` |
| `network_admins` | Platform administrator identities | `auth_user_id PK, admin_role (SUPPORT, CATALOGUE, LOGISTICS, FINANCE, SUPER), is_active` |
| `network_audit_log` | Platform audit, append-only | `id, at, admin_user, tenant_id NULL, action, entity_type, entity_id, before jsonb, after jsonb` |
| `network_settings` | Platform settings (key/value with history) | `key, value jsonb, updated_by, updated_at` |

### Logistics and checkout (Phases 4 and 4B)

| Table | Purpose |
|---|---|
| `network_vehicle_categories`, `network_vehicle_rates`, `network_delivery_adjustments`, `network_delivery_policies` | Central rules (Section 5) |
| `network_regions` (optional) | Region grouping for regional rates and remote-area lists |
| `network_distance_cache` | Cached road distances |
| `network_delivery_quotes` | Quote snapshots (5.8) |
| `network_baskets`, `network_basket_lines` | Server-saved baskets |
| `network_checkouts` | One buyer action → many orders |
| `network_shipments`, `network_shipment_stops`, `network_shipment_orders`, `network_shipment_lines`, `network_shipment_allocations`, `network_shipment_events` | Shipments, consolidation, allocation, milestones |

### Lifecycle, documents, disputes, approvals, payments (Phases 5 and 6)

| Table | Purpose |
|---|---|
| `network_approval_rules` | Buyer approval thresholds (2.11) |
| `network_order_documents` | Proof and documents (2.14) |
| `network_order_issues` | Receiving discrepancies (damaged, short, wrong) |
| `network_disputes`, `network_dispute_lines`, `network_dispute_messages` | Disputes (2.15) |
| `network_order_invoices` | Invoice header per order/dispatch (number, amounts, status, links to the seller's `lb_sales` mirror) |
| `network_order_payments` | Payment claims and confirmations (2.19) |
| `network_counterparty_map` | Each business's own `lb_suppliers` / `lb_customers` row for the other business (8.3) |
| `network_erp_links` | Which mirror records were created for which order/shipment/receipt (idempotency and audit, 8.9) |

### Performance, analytics, commercial (Phases 5B and 7)

| Table | Purpose |
|---|---|
| `network_supplier_metrics` | Periodic rollups (2.20) |
| `network_ratings` | Verified-purchase ratings, if enabled |
| `network_plans`, `network_subscriptions` | Subscription plans and subscribers (Section 9) |
| `network_commercial_agreements` | Recorded agreements (9.2) |
| `network_fee_schedules`, `network_fee_ledger` | Fee definitions and accrued fees |
| `network_promotions` | Promoted listings |
| `network_platform_invoices` | What Umova bills businesses |

## 7.4 Changes to existing network tables (all additive)

| Table | Change |
|---|---|
| `network_offers` | Add `network_product_id`, `sell_unit_id`, `units_per_sell_unit`, `order_multiple`, `valid_from`, `valid_until`, `delivery_terms`, `dispatch_location_id`, `collection_allowed`, `free_delivery_above`, `consumer_visible`, `consumer_price`, `unit_weight_kg`, `unit_volume_m3`. `delivery_fee` stays but is no longer written for new offers |
| `network_orders` | Add `checkout_id`, `quote_id`, `delivery_destination` (jsonb snapshot), `goods_subtotal`, `delivery_charged`, `delivery_borne_by_seller`, `additional_charges`, `landed_total`, timestamp columns (6.3), `has_open_dispute`, `open_dispute_count`; CHECK on `invoice_status` and `payment_status`; extended `status` CHECK (6.3). Existing `buyer_record_id` / `supplier_record_id` are filled in Phase 6 |
| `network_order_lines` | Add `qty_cancelled`, `network_product_id`, price-tier snapshot (`tier_min_qty`, `base_unit_price`), `unit_weight_kg`, `unit_volume_m3`; existing `buyer_product_id` is filled in Phase 6 |
| `network_order_events` | Add `note`, `actor_role`, `related_id`; immutability trigger; change `ON DELETE CASCADE` to `RESTRICT` |
| `network_reservations` | Add `released_reason`; Phase 6 sets `CONSUMED` with `consumed_by_dispatch_id` |

## 7.5 Proposed database functions

Naming follows phase36 (`network_*` public, `_net_*` internal). "Idem." means protected by the phase35 ledger.

| Domain | Function | Caller | Idem. | Notes |
|---|---|---|---|---|
| Catalogue | `network_search_products`, `network_get_product`, `network_match_barcode`, `network_propose_product`, `network_link_offer_product`, `network_request_product_change` | business | propose: yes | 4.3 |
| Catalogue admin | `network_admin_review_queue`, `network_admin_approve_product`, `network_admin_merge_products`, `network_admin_unmerge_products`, `network_admin_edit_product`, `network_admin_resolve_review` | admin | merge: yes | 4.7 |
| Offers | `network_publish_offer` (extended), `network_set_offer_price_breaks`, `network_set_offer_status` (exists), `network_my_offers` (extended), `network_set_buyer_price` (exists) | business | | 2.2, 2.6 |
| Search | `network_search_offers` (extended, server-side filters), `network_search_suppliers`, `network_compare_offers`, `network_price_history` | business | | 2.4, 2.5, 2.21 |
| Public | `network_public_search_products`, `network_public_search_retailers`, `network_public_get_retailer` | anon | | 1.5; allow-listed fields |
| Profiles | `network_my_profile`, `network_save_profile`, `network_save_location`, `network_submit_verification`, `network_get_supplier_profile` | business | | 2.7, 2.8 |
| Admin | `network_admin_verify_business`, `network_admin_suspend_business`, `network_admin_list_*`, plus rate functions below | admin | | 7.7 |
| Logistics | `network_quote_delivery(...)`, `network_admin_save_vehicle_category`, `network_admin_save_rate`, `network_admin_save_adjustment`, `network_admin_save_policy`, `_net_route_cost`, `_net_allocate_shipment` | business / admin | quote: no (pure, stored) | 5.8, 5.9 |
| Checkout | `network_basket_save`, `network_basket_get`, `network_checkout` (creates orders), `network_submit_order` (exists, extended for quote id) | buyer | checkout: yes | 2.9 |
| Approvals | `network_approval_rules_save`, `network_approve_order`, `network_reject_approval` | buyer | approve: yes | 2.11 |
| Orders | `network_confirm_order`, `network_reject_order`, `network_mark_preparing`, `network_cancel_order`, `network_my_orders`, `network_get_order` (all exist; extended) | per side | existing | 6.4 |
| Shipping | `network_create_shipment`, `network_dispatch_order` (extended), `network_update_shipment`, `network_attach_document`, `network_get_shipment` | supplier / buyer | dispatch: yes | 2.12, 2.14 |
| Receiving | `network_receive_order`, `network_map_buyer_product` | buyer | yes | 2.13 |
| Disputes | `network_open_dispute`, `network_respond_dispute`, `network_dispute_message`, `network_escalate_dispute`, `network_admin_resolve_dispute`, `network_close_dispute`; `network_dispute_order` (exists, kept for legacy) | per side / admin | open: yes | 2.15 |
| Invoice / payment | `network_issue_invoice`, `network_issue_credit_note`, `network_claim_payment`, `network_confirm_payment`, `_net_recompute_payment` | per side | yes | 2.19 |
| Status | `_net_recompute_status`, `network_complete_order`, `network_expire_unanswered` (scheduled) | internal / system | | 6.4 |
| ERP | `_net_post_sale_for_dispatch`, `_net_post_po_for_order`, `_net_post_grn_for_receipt`, `_net_post_supplier_payment`, `_net_post_customer_payment`, `_net_post_returns_and_credits` | internal | all idempotent through `network_erp_links` | Section 8 |
| Metrics | `network_my_scorecard`, `network_supplier_summary`, `_net_refresh_metrics` (scheduled), `network_analytics_*` | per side | | 2.20, 2.22 |
| Commercial | `network_admin_save_agreement`, `network_admin_save_fee_schedule`, `_net_accrue_fee`, `network_my_agreements`, `network_my_fees` | admin / business | accrue: yes | Section 9 |

Existing 18 public and 9 internal phase36 functions keep their names, argument lists and error codes; extensions add optional trailing parameters with defaults so existing callers (and the 98-check scenario suite) are not broken.

## 7.6 Permissions

**Rule:** Phases 2 to 5 reuse the existing 24 permission keys (phase28 `pos_all_permissions()`), consistent with the audit. New keys are proposed only where no existing key has the right meaning.

| Action | Key (existing unless noted) |
|---|---|
| Publish and edit offers, price breaks, contract prices | `products.manage` |
| Search, compare, basket, view suppliers | `purchases.create` or `inventory.view` |
| Place, approve (below threshold), cancel orders | `purchases.create` |
| Approve orders above threshold | **`purchases.approve`** (proposed) |
| Receive goods | `inventory.receive` |
| Confirm, reject, prepare, dispatch, shipments, invoices, supplier-side disputes | `sales.create` |
| View sales orders | `sales.view` or `sales.create` |
| Record and confirm payments | `payments.record` (confirm may need `payments.approve`, existing) |
| Profile, locations, connections | `settings.manage` (owner by default) |
| Verification submission | `settings.manage` |
| View network analytics | `reports.export` or `finance.view` |
| Network audit view (own) | `audit.view` |

**Adding a key** (only `purchases.approve` proposed): update `pos_all_permissions()` and `pos_role_default_permissions()` in a new migration (the `pos_staff_permission_overrides` CHECK reads the function), `ROLE_TEMPLATES` in `utils/permissions.js`, `navConfig.js` where relevant, and `tests/permissions.test.mjs` (which parses the SQL and fails if SQL and JS differ, per the phase28 header). Which templates get it is **[OWNER]** D9 (default: owner and manager).

**Platform administrators** are not tenant staff; see 7.7.

## 7.7 Platform administrator identity

No platform-level identity exists (A.7.1). Options:

| Option | Mechanism | For | Against |
|---|---|---|---|
| **A (recommended)** | `network_admins` table keyed by `auth.users.id`; `_net_admin(p_roles text[])` checks `auth.uid()` is an active row **and** the session is not a POS session; admin functions are `SECURITY DEFINER` and granted to `authenticated`, but fail unless `_net_admin` passes | No change to the JWT token hook (whose source is not in the repo); easy to test; audited | Admin UI must sign in with a normal Supabase auth user; need a separate admin route or app |
| B | Custom claim `umova_admin` added by the access-token hook | Clean claim checks | The hook source is not in the zip (A.7.5); modifying it blind is risky |
| C | Admin operations only via service-role Edge Functions with their own auth | Strong separation | More moving parts; harder to test in SQL |

How Umova staff sign in today is unknown (**[OWNER]** D7). Option A requirements: admins can never be tenant staff of the business they act on (`_net_admin` plus an explicit check in review and dispute functions); two-person rule for rate changes and verification overrides is optional (**[OWNER]** D7); every admin call writes `network_audit_log` with before and after values.

## 7.8 Audit trails

| Layer | Mechanism | Status |
|---|---|---|
| Business actions | `_net_audit` / `_net_event` write `pos_audit_log` (tenant-scoped; read needs `audit.view`, phase28 restrictive policy) | **[IMPLEMENTED]** |
| Order history | `network_order_events` (immutable after Phase 5) | **[IMPLEMENTED]**, to be hardened |
| Shipment history | `network_shipment_events` (immutable) | **[PROPOSED]** |
| Dispute history | `network_dispute_messages` (immutable) | **[PROPOSED]** |
| Platform and admin actions | `network_audit_log` (append-only, trigger blocks UPDATE, DELETE, TRUNCATE) | **[PROPOSED]** |
| ERP mirrors | `network_erp_links` (which records were created for which network action) | **[PROPOSED]** |
| Money changes | The fee ledger and platform invoices are append-only; corrections are reversing entries | **[PROPOSED]** |

Retention (**[TECH]** D17): order, shipment, dispute and financial records are kept at least as long as the businesses' own records must be kept (to be confirmed with an adviser, **[LEGAL]**); `pos_client_ops` rows older than 90 days can be pruned once their order is `COMPLETED`.

## 7.9 Indexes

| Index | Purpose |
|---|---|
| `network_offers (status, network_product_id)` partial where `status = 'ACTIVE'` | Grouped search |
| `network_offers (tenant_id, status)` | Seller views (the existing `network_offers_active_idx` is on `(status, tenant_id)`) |
| GIN `gin_trgm_ops` on `network_products` search text and `network_brands.name_normalised` | Fuzzy search and duplicate detection (needs `pg_trgm`, to be confirmed) |
| Unique partial `network_product_barcodes (barcode_normalised) WHERE status = 'ACTIVE'` | One barcode, one product |
| `network_offer_price_breaks (offer_id, min_qty)` unique | Tier lookup |
| `network_business_locations (tenant_id)`; GiST or geohash column for radius search | Location search |
| `network_vehicle_rates (vehicle_category_id, effective_from)` plus exclusion constraint | Rate lookup and no overlap |
| `network_distance_cache (origin_geohash, dest_geohash, provider)` unique | Cache |
| `network_orders (buyer_tenant, status, created_at DESC)` and `(supplier_tenant, status, created_at DESC)` | Status-filtered lists (existing indexes lack status) |
| `network_orders (checkout_id)` | Group view |
| `network_shipment_orders (order_id)`, `network_shipment_events (shipment_id, at)` | Tracking |
| `network_order_events (order_id, created_at)` | **[IMPLEMENTED]** |
| `network_disputes (status)` partial for open items; `(order_id)` | Queues |
| `network_order_payments (order_id)` | Payment recompute |
| `network_erp_links (network_action, order_id)` unique | Idempotency |
| `network_reservations (supplier_tenant, product_id) WHERE status='ACTIVE'` | **[IMPLEMENTED]** |
| `network_catalogue_reviews (status, kind)` | Admin queue |

## 7.10 RLS and access-control design

- **Network tables:** locked (RLS enabled, no policies, no grants), as phase36 does. The scenario suites assert this for every new table (check `has_table_privilege` false for `anon` and `authenticated`, and `relrowsecurity` true), extending the phase36 pattern.
- **Tenant isolation inside functions:** each function derives the caller's tenant with `_net_me()` and filters every query by it (or by `buyer_tenant` / `supplier_tenant`), returning the same "not found" error for rows of other tenants (**[IMPLEMENTED]** in `_net_order_for_update`, which reveals nothing about others' orders).
- **ERP tables (`lb_*`):** existing tenant policies (such as `lb_pb_tenant` on barcodes, **[IMPLEMENTED]**) are unchanged. Network functions write to a business's own `lb_*` rows only when that business is the caller (8.2).
- **Public path:** `network_public_*` return allow-listed columns of opted-in rows only; they are the only functions granted to `anon`.
- **Storage:** documents and logos in private buckets with policies based on tenant-prefixed paths (as `business-logos` in phase28), served by signed URLs; verification documents readable only by the owning tenant and administrators.

## 7.11 Migration dependencies and order

```
phase28_permissions ─┐
phase35_offline_idempotency ─┤
                             └─► phase36_network (existing; deployment status unknown: D1)
                                    └─► phase55 catalogue (needs pg_trgm check)
                                           └─► phase56 pricing (price breaks, validity, history, compare, server filters)
                                                  └─► phase57 admin + profiles + locations + verification   (needed before logistics)
                                                         ├─► phase58 public consumer discovery (needs D6 and profiles' public_listing)
                                                         └─► phase59 logistics + quotes (needs locations, admin rates, edge function)
                                                                └─► phase60 baskets + checkout + shipments
                                                                       └─► phase61 lifecycle + approvals + POD + disputes (new statuses, immutability triggers)
                                                                              ├─► phase62 performance + analytics
                                                                              └─► phase63 ERP integration (a/b/c; needs the precheck outputs for lb_* shapes)
                                                                                     └─► phase64 commercial (agreements, fees, plans, promotions)
```

The numbers are indicative; a phase may split (for example `phase63a_..`). Each file stops with a clear error if its dependencies are missing, as phase36 does.

### C.2h-9 Opening hours, transport estimate, road routing, B2B order map (MAP.md steps A-open-now, F, D, G, 2026-12-13)
All built and tested on SCRATCH databases only; nothing applied to a real database.
1. **Opening hours / "open now" (SQL 0002 edited, 0010 edited, run 02 then 10 then 12 again).** The shop saves a weekly timetable in My Business Profile (7 days, one range per day, overnight allowed, a note). Stored in the existing `opening_hours` JSON as `{text, note, week}`; old free text stays as the note. Times are Kenya time. Shops with only free text are "unknown" and never shown as open. Buyer site: "Open now" filter and "Open now / Closed now" words on cards, shop page and map data. `market_search` gained `p_open_now` (the old signature is dropped, so re-run 0002 whole). Tests: 8 SQL checks (range edges, overnight, all-day, split day, malformed, filter, cards, distance + open-now), 6 timetable unit tests, a UI test of the editor, browser checks; 5 deliberate breaks caught.
2. **Transport charge ESTIMATE (SQL 0014).** Table of rates per vehicle type (base, per km, minimum). Estimate = max(minimum, base + per km x road km), rounded to KES 10; road km = straight line shop to the shopper's chosen place x 1.3, rounded to 0.5 km. Shown beside each transporter in the picker, labelled "Estimate ... agree the price with the transporter". It is NOT a price; Umova Market does not charge it. **The rates in the file (boda 50+30/km min 100; tuk-tuk 100+40, min 150; car 200+50, min 300; pickup 300+60, min 400; van 400+70, min 500; lorry 1000+120, min 1500) are STARTING FIGURES chosen by the developer for trying the screen. They are marked "not confirmed" and the screen says so until Umova sets real ones with `market_set_transport_rate(vehicle, base, per_km, min, true)`** (staff only, not callable by the app). Tests: 18 SQL checks incl. exact figures, minimum, permissions, no shop coordinates in the answer; 5 breaks caught.
3. **Road routing swap-point (step D, no SQL).** OFF unless `VITE_ROUTING_URL` (an OSRM-compatible https address) is set at build time. When set, the collection-trip planner asks it for real road km, minutes per leg and the road line; any failure keeps the labelled estimate. No key anywhere; only the shopper's start place and the public pins of the shops visited are sent. The public OSRM demo server is for light testing, not real traffic; running your own OSRM (free software, needs a server) or another compatible host is the owner's decision and cost. Tests: 6 unit tests (fake service, bad answers, timeout, cache) and a browser test with a faked service (road figures shown; falls back when it fails).
4. **B2B order map (step G, SQL 0015, needs the network phases 36, 57, 61; does nothing if they are missing).** Both businesses of a network order see "Order on a map": the supplier chooses which of its own active places the goods leave from, the buyer chooses which of its places they arrive at. The other business sees that pin only while the order is CONFIRMED, PREPARING, DISPATCHED or PARTIALLY_RECEIVED (label and town only before and after); the supplier's street address is never shown to the buyer; no prices or quantities; a third business is refused; a closed order cannot be changed. Straight-line km and a road estimate. **No live vehicle tracking for B2B: drivers of B2B trips are not app users** (vehicle label and phone on the trip), so the map says it does not follow the vehicle. Tests: 12 DB-level and screen checks on the network scratch DB; 6 breaks caught.
**Run order now:** `phase63_market_01..15`; after 0002 re-runs, run 0010, 0012 again.
**Suites at this point:** market SQL 281/281 (also run with PostGIS off earlier at step C); buyer unit 35/35; My Business network UI 24/24; seller UI 8/8; timetable unit tests 6/6; buyer browser maps ALL PASS (tile requests blocked in the sandbox show as one console-noise check).
**NOT verified:** anything on a real Supabase; real map tiles and appearance; real phones/GPS; real OSRM; the starting transport rates (not real); Kiswahili for the new texts is unreviewed; "open now" depends on shops entering weekly hours (none do yet); B2B map needs businesses to have saved places with pins; the location log clean-up must be scheduled by you; seller/transporter screens do not show the location log; trip plans are not saved with orders.
