# Umova Market: what is built and what is not (against spec section 23)

Verified = tested here. Not verified = written but never run against your real data.

| Area | Status |
|---|---|
| Search, combined filters, sorts, paging; out-of-stock hidden; exact stock never shown | SQL verified (scratch DB, 164 checks). Screen: demo data only |
| Manual location, optional GPS, Nairobi default | Built; GPS prompt not tested on a real device |
| Distance | Straight-line, rounded to 0.5 km and labelled. NOT road distance (no routing service) |
| Map | Schematic/list fallback only. MapLibre/OSM/OSRM not built |
| Retail and bulk/wholesale prices, price time shown | SQL verified; price time needs `market_sync_prices` to run (not scheduled) |
| Unified basket, parent checkout, one child order per shop | SQL verified incl. retry-safe checkout, price-change refusal, oversell refusal |
| Basket comparison (one shop / several / convenience); unknown delivery never invented | Logic unit-tested (9 tests); screen checked in browser with demo data |
| Three ways to receive goods: collect, shop delivers, own (vetted) transporter | SQL verified (164 checks incl. transporter vetting, nearby list by distance from the shop, hand-over, rating, loss/damage reports). Buyer screens built and browser-tested on demo data |
| Transporter vetting | Function exists (service role only). NO staff screen. Transporter application form built for the buyer site; a transporter's own jobs screen is NOT built |
| Transporter nearness | Straight-line distance from the shop to the transporter's base, rounded to 0.5 km; falls back to "areas covered" when coordinates are missing. Road distance NOT built |
| Transport price | Never set or guessed by the platform: shown as agreed directly with the transporter |
| Language | English by default; Kiswahili switch (EN/SW). Kiswahili text written by me, NOT reviewed by a native speaker. Shop and product names stay as shops entered them |
| Order lifecycle, cancel, confirm received | SQL verified; buyer screens built (demo) |
| Verified-purchase reviews, shop reply, price reports | SQL verified. Shop-side screens NOT built (RPCs only) |
| Shopping insights (estimated vs actual savings kept separate) | SQL verified; screen built |
| Seller dashboard | SQL only, no screen |
| Review moderation | Function exists (service role only); no staff screen |
| Payments, commissions, fees | NOT built (spec leaves open) |
| ERP sale and stock posting from an order | NOT built: stock is only reserved |
| Rate limiting | Only a per-shopper daily checkout cap |
| Real-database run | NOT done. Nothing was applied to any real database |
| Mutation testing of the Market SQL tests | NOT done (done for earlier B2B phases) |
| Live Supabase screens | NOT run: the screens were tested on the built-in demo adapter; the Supabase adapter was written to match the RPC names but not exercised |
