# Umova location and mapping: audit and implementation plan (against MAP.md)
Date: 2026-12-12. Nothing in this file is applied to any real database. Everything marked "built" was tested on scratch data only.

## 1. Audit: what already exists (do not rebuild)
| MAP.md need | Already built | Where |
|---|---|---|
| Business places, branches, a main place, a dispatch point, pin | Yes: My Business Profile, "My places" (many places per business, one main, one "sends goods from here", pin by tap or GPS) | network_business_locations, PlaceSheet |
| Public marketplace shows only what the owner chooses | Yes for ONE place per shop (the main place), pin shared only if the owner says so, rounded about 110 m; stock, cost, ERP data never exposed | market_seller_profiles (copied from the main place by 0009) |
| Map: MapLibre + OpenStreetMap, pins, current location, list/map switch | Yes (Home map, shop map, order map, pin picker) | GeoMap, MapCard |
| Nearby shops, search by name, category, price, sort by distance/price/rating, radius | Yes (market_search: radius up to 500 km, sorts DISTANCE / PRICE / RATING; nearby shops; shops in map view) | 0002, 0010 |
| Distance: straight line | Yes (haversine, shops rounded to 0.5 km; in-delivery 0.1 km) | 0002, 0010 |
| Delivery pin, live vehicle location only while on the way, stop sharing, deleted on delivery | Yes | 0010 |
| Transporter: vehicle types, area, job list with pick-up and drop-off | Yes (apply, vetting, find near a shop, jobs) | 0006, 0010 |
| Multi-shop basket: separate seller orders per shop | Yes (one checkout, one order per shop) | 0003 |
| Private data stays private, tenant isolation | Yes, enforced in the database and tested | all |

## 2. Gaps against MAP.md
1. PostGIS: not used (bounding-box index + haversine).
2. Road distance, travel time, route lines, directions in the app: none (only a labelled straight-line x1.3 estimate).
3. Branch, warehouse and collection-point TYPES, and publishing several places per shop: only the main place is public.
4. Customer saved locations (home, work): none. Manual place picking exists only as a town/area choice.
5. Distance filter chips 2 / 5 / 10 km and "open now": radius exists in the API; chips and opening-hours filter not confirmed in the UI.
6. Multi-shop collection route planning (which shop first, one journey): none.
7. Transport charge from standard per-km rates per vehicle category: not built (the shopper agrees the price with the transporter today; quote approval is also unbuilt).
8. Delivery lifecycle for the shop-delivery / transporter path is built (placed, accepted, ready, dispatched or collected, received). The words in MAP.md (PO approved, in shipment, delivered, accepted) belong to the B2B network orders, which do not yet have live tracking or the map.
9. Consent record for location sharing (location_permissions): sharing is an explicit button per delivery today; no stored consent log.
10. Route caching, background processing, load testing: none.

## 3. Proposed order of work (small steps, each tested before the next)
- **Step A, locations model (DONE 2026-12-13):** place TYPE (branch, warehouse, collection point, shop), a per-place "public on Umova Market" switch, collection points shown on the shop page; the market keeps reading My Business (no second copy of the data typed).
- **Step B, discovery polish (saved locations DONE; open-now needs structured hours):** 2/5/10 km chips, open-now, sort buttons, saved customer locations (private to the customer).
- **Step C, PostGIS (DONE 2026-12-13, see audit md C.2h-6):** enable the extension where available, geography column + GiST index on public places, nearby queries moved onto it; keep the current functions as the fallback. Tests compare PostGIS and the current results.
- **Step D, routing:** a routing service behind ONE server-side function (so the provider can be swapped: OSRM, Valhalla or a hosted one). Returns road km, minutes (always shown as "about"), route line; results cached by rounded start/end so repeated trips cost nothing.
- **Step E, multi-shop collection plan (DONE 2026-12-13, estimate-based):** order the shops of one basket into an efficient route and show one map with all stops and total distance/time.
- **Step F, transport charge:** standard per-km rate table per vehicle category (set by Umova, editable by staff), estimate = road km x rate with a minimum; shown as an estimate, agreed in the order.
- **Step G, B2B network orders on the same map and live tracking** (reuses 0010 functions).
- **Step H, consent log and retention** for location sharing; load and scale tests.

## 4. Decisions I need from you (they affect cost)
1. **Routing service.** Free public OSRM demo servers are not allowed for production traffic. Options: (a) self-host OSRM with the Kenya OpenStreetMap extract on a small server (about USD 5 to 20 per month, you maintain it); (b) a hosted routing provider with a free tier (limits apply, may charge later); (c) start with straight-line x1.3 estimate only and add routing later. Recommended: (c) now, (a) when real orders justify it.
2. **PostGIS.** Supabase supports it (free, an extension switch). Confirm I may add `create extension postgis` to the staging project first.
3. **Transport rates.** Do you have agreed per-km rates per vehicle category (boda, car, van, pickup, truck)? I will not invent numbers.

## 5. Rules kept
No paid service without your approval; no keys in the browser except public map-style keys; nothing applied to production; each step tested on scratch data; what was not verified is said plainly.
