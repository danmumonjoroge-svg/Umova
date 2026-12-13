-- phase65 + Umova Market: My Business stays the single source of truth for the shop's location, and the market never sees the private words or the exact pin.
-- SCRATCH database with phase57..62, phase65 and phase63_market_01..12 applied. Run after phase57_scenarios.sql (reuses chk, try, as_biz, kvv, put and tenant N, which has no place yet).
\set N '00000000-0000-0000-0000-0000000000a5'
\set SUP 'products.manage,sales.create,sales.view,inventory.view,settings.manage'

SELECT as_biz(:'N', :'SUP');
SELECT chk('65m: before any location, the market says the shop place with a town is missing', market_my_profile() -> 'missing' ? 'shop place with a town');
SELECT network_save_location(NULL, 'Main shop', -1.24567, 36.65432, 'Blue gate, 2nd floor', 'Kiambu', 'Kikuyu', NULL, NULL, 'PIN', 'Kikuyu Town Market, Row C', 'Next to Total petrol station', 22);
SELECT market_save_profile(false, false, NULL, NULL, false, NULL, NULL, true);
SELECT chk('65m: the market copy took the town, county and pin from My Business (single source of truth)',
  (SELECT town = 'Kikuyu' AND county = 'Kiambu' AND latitude = -1.245670 AND longitude = 36.654320 FROM market_seller_profiles WHERE tenant_id = :'N'));
SELECT put('sid', (SELECT public_id::text FROM market_seller_profiles WHERE tenant_id = :'N'));

-- a shopper (anonymous) sees the public shop
SELECT chk('65m: the shop is public and found by a shopper', (SELECT is_public FROM market_seller_profiles WHERE tenant_id = :'N'));
SELECT chk('65m: sharing is opt-in: until the owner shares it the shopper gets NO pin, only town and county',
  (SELECT (j ->> 'pin') IS NULL AND j ->> 'town' = 'Kikuyu' AND j ->> 'county' = 'Kiambu' FROM (SELECT market_seller(kvv('sid')::uuid, -1.25, 36.66) j) x));
SELECT chk('65m: nothing the shopper can read carries the private words, the exact pin, the accuracy or the tenant',
  (SELECT t NOT LIKE '%Kikuyu Town Market%' AND t NOT LIKE '%Total petrol%' AND t NOT LIKE '%Blue gate%' AND t NOT LIKE '%1.24567%' AND t NOT LIKE '%36.65432%' AND t NOT ILIKE '%accuracy%' AND t NOT LIKE '%' || :'N' || '%'
     FROM (SELECT market_seller(kvv('sid')::uuid, -1.25, 36.66)::text || market_shop_places(kvv('sid')::uuid, -1.25, 36.66)::text || market_shops_in_view(-1.5, 36.5, -1.0, 37.0)::text || market_nearby_sellers(-1.25, 36.66)::text t) x));

-- the owner opts in to the pin: the shopper gets the ROUNDED pin only
SELECT market_save_profile(true, false, NULL, NULL, false, NULL, NULL, true);
SELECT chk('65m: after the owner shares the pin, the shopper sees it rounded to 3 places (about 110 m), not the saved pin',
  (SELECT (j -> 'pin' ->> 'lat')::numeric = -1.246 AND (j -> 'pin' ->> 'lng')::numeric = 36.654 FROM (SELECT market_seller(kvv('sid')::uuid) j) x));
SELECT chk('65m: the exact pin is still not in anything a shopper can read',
  (SELECT t NOT LIKE '%1.24567%' AND t NOT LIKE '%36.65432%' AND t NOT LIKE '%Kikuyu Town Market%' FROM (SELECT market_seller(kvv('sid')::uuid)::text || market_shops_in_view(-1.5, 36.5, -1.0, 37.0)::text t) x));

-- the owner moves the pin in My Business: the market follows at once, still rounded
SELECT network_save_location((SELECT id FROM network_business_locations WHERE tenant_id = :'N' AND is_default AND is_active), 'Main shop', -1.30011, 36.70022, NULL, 'Kiambu', 'Kikuyu');
SELECT chk('65m: moving the pin in My Business moves the market copy (one source of truth)',
  (SELECT latitude = -1.300110 AND longitude = 36.700220 FROM market_seller_profiles WHERE tenant_id = :'N')
  AND (SELECT (market_seller(kvv('sid')::uuid) -> 'pin' ->> 'lat')::numeric = -1.300 FROM (SELECT 1) y));
-- the owner clears the town: the market must stop showing the shop (no half-set location goes public)
SELECT network_save_location((SELECT id FROM network_business_locations WHERE tenant_id = :'N' AND is_default AND is_active), 'Main shop', -1.30011, 36.70022, NULL, 'Kiambu', '');
SELECT chk('65m: a place without a town takes the shop off the market', (SELECT NOT is_public FROM market_seller_profiles WHERE tenant_id = :'N'));

SELECT 'phase65 market: ' || count(*) FILTER (WHERE ok) || ' passed, ' || count(*) FILTER (WHERE NOT ok) || ' failed' FROM t_res WHERE name LIKE '65m:%';
SELECT n, name FROM t_res WHERE NOT ok;
