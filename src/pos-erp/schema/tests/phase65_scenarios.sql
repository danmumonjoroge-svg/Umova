-- Scenarios for phase65 (easy business-location setup) on a SCRATCH database. Run AFTER phase57_scenarios.sql in the same database (it reuses chk, try, as_biz, kvv, put and the tenants).
-- Results are added to t_res.
\set S '00000000-0000-0000-0000-0000000000a1'
\set B '00000000-0000-0000-0000-0000000000a2'
\set N '00000000-0000-0000-0000-0000000000a5'
\set SUP 'products.manage,sales.create,sales.view,inventory.view,settings.manage'
\set BUY 'purchases.create,inventory.view'

SELECT chk('65: the new columns and the 13-argument function exist; the old 10-argument one is gone (no overload)',
  (SELECT count(*) FROM information_schema.columns WHERE table_name = 'network_business_locations' AND column_name IN ('area_text','landmark','gps_accuracy_m')) = 3
  AND (SELECT count(*) FROM pg_proc WHERE proname = 'network_save_location') = 1
  AND (SELECT pronargs FROM pg_proc WHERE proname = 'network_save_location') = 13);

-- first-time setup with the phone's pin (tenant N has no place yet)
SELECT as_biz(:'N', :'SUP');
SELECT chk('65: a business with no place has none listed', jsonb_array_length(network_my_locations()) = 0);
SELECT put('n1', (network_save_location(NULL, 'Main shop', -1.2456, 36.6543, 'Blue gate, 2nd floor', 'Kiambu', 'Kikuyu', NULL, NULL, 'PIN', 'Kikuyu Town Market, Row C', 'Next to Total petrol station', 18.4) -> 0 ->> 'id'));
SELECT chk('65: first place: main + dispatch point, area, landmark and the phone accuracy are saved',
  (SELECT is_default AND is_dispatch_point AND area_text = 'Kikuyu Town Market, Row C' AND landmark = 'Next to Total petrol station' AND gps_accuracy_m = 18.4 AND address_text = 'Blue gate, 2nd floor'
     FROM network_business_locations WHERE id = kvv('n1')::uuid));
SELECT chk('65: the owner view returns the new fields', (SELECT (e ->> 'area_text') = 'Kikuyu Town Market, Row C' AND (e ->> 'landmark') = 'Next to Total petrol station' AND (e ->> 'gps_accuracy_m')::numeric = 18.4
  FROM jsonb_array_elements(network_my_locations()) e LIMIT 1));

-- validation
SELECT chk('65: a pin is still required', try($q$select network_save_location(NULL,'Shop',NULL,NULL,NULL,NULL,NULL,NULL,NULL,'PIN','Market','Landmark',10)$q$) = '22023');
SELECT chk('65: area and landmark are limited to 100 characters', try(format($q$select network_save_location(NULL,'Shop',-1.2,36.7,NULL,NULL,NULL,NULL,NULL,'PIN',%L)$q$, repeat('a', 101))) = '22023'
  AND try(format($q$select network_save_location(NULL,'Shop',-1.2,36.7,NULL,NULL,NULL,NULL,NULL,'PIN',NULL,%L)$q$, repeat('a', 101))) = '22023');
SELECT chk('65: the old 10-argument call shape still works (existing callers)', try($q$select network_save_location(NULL,'Store',-1.30,36.80,NULL,'Nairobi','Industrial Area')$q$) = 'OK');
SELECT network_save_location(NULL, 'Yard', -1.31, 36.81, NULL, 'Nairobi', 'Embakasi', NULL, NULL, 'PIN', NULL, NULL, -5);
SELECT chk('65: a nonsense accuracy is ignored, not stored', (SELECT gps_accuracy_m IS NULL FROM network_business_locations WHERE tenant_id = :'N' AND label = 'Yard'));

-- editing: keep / clear / move rules
SELECT network_save_location(kvv('n1')::uuid, 'Main shop', -1.2456, 36.6543, 'Blue gate, 2nd floor', 'Kiambu', 'Kikuyu');
SELECT chk('65: an edit that sends no area, landmark or accuracy keeps all three (the pin did not move)',
  (SELECT area_text = 'Kikuyu Town Market, Row C' AND landmark = 'Next to Total petrol station' AND gps_accuracy_m = 18.4 FROM network_business_locations WHERE id = kvv('n1')::uuid));
SELECT network_save_location(kvv('n1')::uuid, 'Main shop', -1.2456, 36.6543, 'Blue gate, 2nd floor', 'Kiambu', 'Kikuyu', NULL, NULL, 'PIN', '', NULL, NULL);
SELECT chk('65: an empty area clears it; the landmark stays', (SELECT area_text IS NULL AND landmark = 'Next to Total petrol station' FROM network_business_locations WHERE id = kvv('n1')::uuid));
SELECT network_save_location(kvv('n1')::uuid, 'Main shop', -1.2470, 36.6600, 'Blue gate, 2nd floor', 'Kiambu', 'Kikuyu');
SELECT chk('65: the owner drags the pin by hand (no accuracy sent): the phone accuracy is cleared', (SELECT gps_accuracy_m IS NULL AND latitude = -1.247 FROM network_business_locations WHERE id = kvv('n1')::uuid));
SELECT network_save_location(kvv('n1')::uuid, 'Main shop', -1.2475, 36.6605, NULL, 'Kiambu', 'Kikuyu', NULL, NULL, 'PIN', NULL, NULL, 240);
SELECT chk('65: a new phone fix stores its accuracy', (SELECT gps_accuracy_m = 240 FROM network_business_locations WHERE id = kvv('n1')::uuid));

-- main place and dispatch rules are unchanged
SELECT chk('65: exactly one main place, and the first stays main when others are added', (SELECT count(*) FROM network_business_locations WHERE tenant_id = :'N' AND is_active AND is_default) = 1
  AND (SELECT is_default FROM network_business_locations WHERE id = kvv('n1')::uuid)
  AND (SELECT count(*) FROM network_business_locations WHERE tenant_id = :'N' AND is_active AND NOT is_default AND NOT is_dispatch_point) = 2);
SELECT chk('65: the main place still cannot be switched off directly', try(format($q$select network_save_location(%L,'Main shop',-1.2475,36.6605,NULL,NULL,NULL,false)$q$, kvv('n1'))) = '22023');

-- who may do what
SELECT as_biz(:'B', :'BUY');
SELECT chk('65: a user without settings.manage cannot set a location', try($q$select network_save_location(NULL,'Shop',-1.2,36.7,NULL,NULL,NULL,NULL,NULL,'PIN','Market','Landmark',10)$q$) = '42501');
SELECT as_biz(:'B', :'SUP');
SELECT chk('65: another business cannot change my area or landmark', try(format($q$select network_save_location(%L,'Mine now',-1,36,NULL,NULL,NULL,NULL,NULL,'PIN','Hacked','Hacked',1)$q$, kvv('n1'))) = '42501');
SELECT chk('65: another business does not see my place in its own list', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_my_locations()) e WHERE e ->> 'area_text' ILIKE '%Kikuyu Town%'));

-- privacy: what OTHER businesses see never carries the pin or any of the private words
SELECT as_biz(:'N', :'SUP');
SELECT network_save_location(kvv('n1')::uuid, 'Main shop', -1.2475, 36.6605, 'Blue gate, 2nd floor', 'Kiambu', 'Kikuyu', NULL, NULL, 'PIN', 'Kikuyu Town Market, Row C', 'Next to Total petrol station', 30);
SELECT network_save_my_profile('New Shop', 'Sells things', NULL, ARRAY['Shop'], ARRAY['SUPPLIER'], true, NULL, NULL);
SELECT as_biz(:'B', :'SUP');
SELECT chk('65: what another business sees shows town and county only (no coordinates, area, landmark, directions)',
  (SELECT t LIKE '%Kikuyu%' AND t LIKE '%Kiambu%' AND t NOT LIKE '%Kikuyu Town Market%' AND t NOT LIKE '%Total petrol%' AND t NOT LIKE '%Blue gate%' AND t NOT LIKE '%36.66%' AND t NOT LIKE '%1.247%'
     AND t NOT ILIKE '%latitude%' AND t NOT ILIKE '%longitude%' AND t NOT ILIKE '%accuracy%' FROM (SELECT network_supplier_profile(:'N')::text t) x));

SELECT 'phase65: ' || count(*) FILTER (WHERE ok) || ' passed, ' || count(*) FILTER (WHERE NOT ok) || ' failed' FROM t_res WHERE name LIKE '65:%';
SELECT n, name FROM t_res WHERE NOT ok;
