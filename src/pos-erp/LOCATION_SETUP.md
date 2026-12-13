# Easy business location setup (My Business Profile)

**Owner flow:** My Business Profile > Set business location > "Use my phone location" > check the red pin > drag or tap to fix > Save.
The owner never sees or types latitude/longitude. Coordinates exist only in code and in `network_business_locations`.

## What changed
- `utils/locationKit.js` (new): GPS capture (keeps the best reading for up to 15 s), plain-words errors, county list, `locationStatus()` (Not set / Saved / Needs confirmation), `isSavablePin()` (never saves a guessed Nairobi pin).
- `components/market/GeoMap.jsx`: `kind:'pin'` marker, `draggable` + `onMarkerDrag`, `focus`, `accuracy` circle, `onLocate` / `onCentre` buttons, `emptyView` (Kenya view, no guessed pin). Old props unchanged.
- `utils/mapKit.js`: `circlePolygon`.
- `components/network/PlaceSheet.jsx`: rebuilt. Fields: name, county, town, estate/market/street, landmark, private directions. Main/dispatch switches kept (hidden for the very first place, which is always both).
- `pages/NetworkProfilePage.jsx`: location status card with "Set business location" / "Update location" (opens the same sheet for the main place; no second store), save confirmation.
- `services/networkService.js`: `saveLocation` passes `areaText`, `landmark`, `gpsAccuracyM`.
- `schema/phase65_location_details.sql`: three optional columns on the existing table + `network_save_location` with 3 extra optional trailing args. Idempotent. **Run on staging first, before deploying the app** (the app sends the new args).

## Needs confirmation means
Main place saved with a phone accuracy looser than 150 m and the pin not moved by hand, or town missing, or an old hand-typed pin (`MANUAL`).

## Privacy (unchanged, tested)
`area_text`, `landmark`, `address_text`, `gps_accuracy_m` are owner-only. Other businesses and the market see town/county; the market pin is shared only if the owner opts in, and is rounded.

## Tests
- `node --test tests/location_kit.test.mjs` (15)
- `schema/tests/phase65_scenarios.sql` after `phase57_scenarios.sql` (18 checks); `schema/tests/phase65_market_scenarios.sql` on a DB with phase63_market_01..12 (9 checks)
- `tests/network-ui/ui.test.jsx` (8 new location tests, 31 total)
