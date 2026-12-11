-- Scenarios for phase59 (logistics pricing and delivery quotes) on a SCRATCH database (run by phase59_run.sh). Results land in t_res.
-- Money checks use the worked examples of the blueprint: A (one light pickup), B (heavier load picks the truck), C (remote-area adjustment), E (free delivery).
-- Rates and policy are set through the administrator API for TODAY (Africa/Nairobi), so nothing here depends on the calendar date.
CREATE TABLE t_res (n serial, name text, ok boolean);
CREATE TABLE kv (k text PRIMARY KEY, v text);
GRANT ALL ON t_res, kv TO PUBLIC; GRANT USAGE ON SEQUENCE t_res_n_seq TO PUBLIC;
CREATE FUNCTION chk(p_name text, p_ok boolean) RETURNS void LANGUAGE sql AS $$ INSERT INTO t_res(name, ok) VALUES (p_name, coalesce(p_ok, false)) $$;
CREATE FUNCTION try(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION trym(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
CREATE FUNCTION kvv(p text) RETURNS text LANGUAGE sql AS $$ SELECT v FROM kv WHERE k = p $$;
CREATE FUNCTION put(k text, v text) RETURNS void LANGUAGE sql AS $$ INSERT INTO kv VALUES (k, v) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v $$;
CREATE FUNCTION as_biz(t text, perms text, uid text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('test.tenant', t, false), set_config('test.perms', perms, false), set_config('test.pos', 'on', false), set_config('test.uid', coalesce(uid, ''), false) $$;
CREATE FUNCTION as_admin(uid text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('test.tenant', '', false), set_config('test.perms', '', false), set_config('test.pos', 'off', false), set_config('test.uid', coalesce(uid, ''), false) $$;
CREATE FUNCTION ln(p_offer text, p_qty numeric) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_array(jsonb_build_object('offer_id', p_offer, 'qty', p_qty)) $$;
-- a delivery quote to the buyer's saved place B1
CREATE FUNCTION qd(p_lines jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT network_quote_delivery(p_lines, 'DELIVERY', kvv('locB')::uuid) $$;
CREATE FUNCTION dn(j jsonb, k text) RETURNS numeric LANGUAGE sql AS $$ SELECT (j ->> k)::numeric $$;
GRANT EXECUTE ON FUNCTION chk(text, boolean), try(text), trym(text), kvv(text), put(text, text), as_biz(text, text, text), as_admin(text), ln(text, numeric), qd(jsonb), dn(jsonb, text) TO PUBLIC;

\set S  '00000000-0000-0000-0000-0000000000a1'
\set B  '00000000-0000-0000-0000-0000000000a2'
\set S2 '00000000-0000-0000-0000-0000000000a3'
\set X  '00000000-0000-0000-0000-0000000000a4'
\set SUPER   '00000000-0000-0000-0000-00000000f001'
\set SUPPORT '00000000-0000-0000-0000-00000000f002'
\set CAT     '00000000-0000-0000-0000-00000000f003'
\set LOG     '00000000-0000-0000-0000-00000000f004'
\set PLAIN   '00000000-0000-0000-0000-00000000f007'
\set SUP 'products.manage,sales.create,sales.view,inventory.view,settings.manage'
\set BUY 'purchases.create,inventory.view'
\set NOPERM 'nothing.here'
\set C1 '00000000-0000-0000-0000-0000000000c1'
\set C2 '00000000-0000-0000-0000-0000000000c2'
\set C3 '00000000-0000-0000-0000-0000000000c3'
\set E1 '00000000-0000-0000-0000-0000000000e1'

INSERT INTO pos_tenants VALUES (:'S','Mwangi Wholesalers','0700000001','approved'),(:'B','Kikuyu Retail','0700000002','approved'),
  (:'S2','Limuru Traders','0700000003','approved'),(:'X','Other Shop','0700000004','approved');
INSERT INTO auth.users VALUES (:'SUPER'),(:'SUPPORT'),(:'CAT'),(:'LOG'),(:'PLAIN');
INSERT INTO network_admins (auth_user_id, display_name, admin_role) VALUES (:'SUPER','Sue Super','SUPER'),(:'SUPPORT','Sam Support','SUPPORT'),(:'CAT','Cathy Catalogue','CATALOGUE'),(:'LOG','Lou Logistics','LOGISTICS');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1',:'S',true),('00000000-0000-0000-0000-0000000000d2',:'S2',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, reorder_level, name, sku, cost_price, selling_price, is_active) VALUES
 (:'C1',:'S',true,5,'Sugar 1kg','SECRET-C1',60,120,'active'),(:'C2',:'S',true,5,'Bulky Foam','SECRET-C2',20,40,'active'),(:'C3',:'S',true,5,'No Load Item','SECRET-C3',10,20,'active'),
 (:'E1',:'S2',true,5,'Sugar S2','SECRET-E1',60,125,'active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES
 (:'S','00000000-0000-0000-0000-0000000000d1',:'C1',50000),(:'S','00000000-0000-0000-0000-0000000000d1',:'C2',50000),(:'S','00000000-0000-0000-0000-0000000000d1',:'C3',50000),
 (:'S2','00000000-0000-0000-0000-0000000000d2',:'E1',50000);
-- places (a pin each): the seller S sends from Nairobi; the buyer B receives in Ruiru, Kiambu. S2 has said nothing about where it sends from.
INSERT INTO network_business_locations (tenant_id, label, latitude, longitude, county, town, is_default, is_dispatch_point) VALUES (:'S','Main yard',-1.2921,36.8219,'Nairobi','Nairobi',true,true);
INSERT INTO network_business_locations (tenant_id, label, latitude, longitude, county, town, is_default) VALUES (:'B','Shop',-1.1000,36.9000,'Kiambu','Ruiru',true);
SELECT put('locS', (SELECT id::text FROM network_business_locations WHERE tenant_id = :'S'));
SELECT put('locB', (SELECT id::text FROM network_business_locations WHERE tenant_id = :'B'));

SELECT as_biz(:'S', :'SUP');
SELECT put('np', (network_propose_product('P59-SUGAR-0001','Sugar','Kabras',null,1,'kg','UNIT',1) #>> '{product,id}'));
SELECT put('oS', network_publish_offer(:'C1','SHOW',300,10,true,true,'{}',2,0,null, kvv('np')::uuid, '[{"min_qty":10,"unit_price":280},{"min_qty":40,"unit_price":250}]') ->> 'offer_id');
SELECT put('oBulk', network_publish_offer(:'C2','SHOW',100,1,true,true,'{}',2,0,null, null, null) ->> 'offer_id');
SELECT put('oNoLoad', network_publish_offer(:'C3','SHOW',50,1,true,true,'{}',2,0,null, null, null) ->> 'offer_id');
SELECT as_biz(:'S2', :'SUP');
SELECT put('oS2', network_publish_offer(:'E1','SHOW',100,1,true,true,'{}',2,0,null, null, null) ->> 'offer_id');

-- ============ 1. locked tables, grants ============
SELECT chk('the six new tables have row security on', (SELECT count(*) FROM pg_class WHERE relname IN ('network_vehicle_categories','network_vehicle_rates','network_delivery_adjustments','network_delivery_policies','network_distance_cache','network_delivery_quotes') AND relrowsecurity) = 6);
SELECT chk('no business or visitor has any right on them', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['network_vehicle_categories','network_vehicle_rates','network_delivery_adjustments','network_delivery_policies','network_distance_cache','network_delivery_quotes']) t,
  unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r, t, p)));
SELECT chk('internal helpers and the two service-role functions are closed to businesses and visitors', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['_net_rate_overlap_guard()','_net_geo_key(numeric,numeric,numeric,numeric)',
  '_net_haversine_km(numeric,numeric,numeric,numeric)','_net_policy_on(date)','_net_dispatch_location(uuid)','_net_distance(numeric,numeric,numeric,numeric,boolean,numeric)','_net_quote_public(network_delivery_quotes)',
  'network_distance_origin(uuid)','network_record_distance(numeric,numeric,numeric,numeric,numeric,numeric,text)']) f, unnest(ARRAY['anon','authenticated']) r WHERE has_function_privilege(r, f, 'EXECUTE')));
SELECT chk('the 13 API functions: signed-in yes, visitors no', (SELECT count(*) FROM pg_proc WHERE proname IN ('network_my_delivery_settings','network_set_delivery_settings','network_offer_load','network_set_offer_load','network_quote_delivery',
  'network_get_delivery_quote','network_admin_logistics','network_admin_save_vehicle_category','network_admin_save_rate','network_admin_save_adjustment','network_admin_save_policy','network_admin_set_distance','network_admin_set_product_load')
  AND has_function_privilege('authenticated', oid, 'EXECUTE') AND NOT has_function_privilege('anon', oid, 'EXECUTE') AND prosecdef AND proconfig::text ~ 'search_path') = 13);

-- ============ 2. the LOGISTICS gate ============
SELECT as_admin(:'SUPPORT');
SELECT chk('SUPPORT cannot read or change logistics', try('select network_admin_logistics()') = '42501'
  AND try($q$select network_admin_save_policy(current_date,'ROUND_TRIP',1,3,30,true,null,false,1.3,1500,'try')$q$) = '42501');
SELECT as_admin(:'PLAIN');
SELECT chk('a signed-in non-administrator is refused', try('select network_admin_logistics()') = '42501');
SELECT as_biz(:'S', :'SUP', :'LOG');
SELECT chk('a business session is refused even when the user is an administrator', try('select network_admin_logistics()') = '42501');
SELECT as_admin(:'CAT');
SELECT chk('CATALOGUE cannot use logistics but can set a product weight', try('select network_admin_logistics()') = '42501'
  AND try(format($q$select network_admin_set_product_load(%L, 15, 0.045, 'carton weights')$q$, kvv('np'))) = 'OK');
SELECT as_admin(:'LOG');
SELECT chk('LOGISTICS reads its settings and may set a product weight too', try('select network_admin_logistics()') = 'OK' AND try(format($q$select network_admin_set_product_load(%L, 15, 0.045, 'same again')$q$, kvv('np'))) = 'OK');
SELECT as_admin(:'SUPER');
SELECT chk('SUPER passes', try('select network_admin_logistics()') = 'OK');

-- ============ 3. not set up yet ============
SELECT as_biz(:'B', :'BUY');
SELECT put('r0', qd(ln(kvv('oS'), 40)) ->> 'reason');
SELECT chk('before any rate or policy exists, delivery says NOT_SET_UP', kvv('r0') = 'NOT_SET_UP');
SELECT chk('collection still works and costs nothing extra', (network_quote_delivery(ln(kvv('oS'), 40), 'COLLECTION') ->> 'landed_total')::numeric = 10000
  AND (network_quote_delivery(ln(kvv('oS'), 40), 'COLLECTION') ->> 'delivery_charged')::numeric = 0);

-- ============ 4. administrators set the numbers ============
SELECT as_admin(:'LOG');
SELECT put('cPick', network_admin_save_vehicle_category(null,'PICKUP','Pickup','Small pickup',1000,3,1,true,1,'launch') ->> 'id');
SELECT put('cTruck', network_admin_save_vehicle_category(null,'TRUCK','Small truck','',3000,12,1,true,2,'launch') ->> 'id');
SELECT chk('two categories exist', (SELECT jsonb_array_length(network_admin_logistics() -> 'categories')) = 2);
SELECT chk('a duplicate code, bad code, zero capacity and a missing reason are refused', try($q$select network_admin_save_vehicle_category(null,'PICKUP','x2','',10,1,1,true,1,'dup')$q$) = '22023'
  AND try($q$select network_admin_save_vehicle_category(null,'bad code','Name','',10,1,1,true,1,'r')$q$) = '22023'
  AND try($q$select network_admin_save_vehicle_category(null,'ZERO','Name','',0,1,1,true,1,'r')$q$) = '22023'
  AND try($q$select network_admin_save_vehicle_category(null,'NOREASON','Name','',10,1,1,true,1,'')$q$) = '22023');
SELECT put('rPick', network_admin_save_rate(kvv('cPick')::uuid, 45, 300, 800, (now() AT TIME ZONE 'Africa/Nairobi')::date, 'launch rate') ->> 'id');
SELECT put('rTruck', network_admin_save_rate(kvv('cTruck')::uuid, 85, 900, 2500, (now() AT TIME ZONE 'Africa/Nairobi')::date, 'launch rate') ->> 'id');
SELECT chk('a rate in the past is refused', try(format($q$select network_admin_save_rate(%L, 50, 300, 800, ((now() AT TIME ZONE 'Africa/Nairobi')::date - 1), 'old')$q$, kvv('cPick'))) = '22023');
SELECT chk('negative rates and a missing reason are refused', try(format($q$select network_admin_save_rate(%L, -1, 300, 800, ((now() AT TIME ZONE 'Africa/Nairobi')::date), 'neg')$q$, kvv('cPick'))) = '22023'
  AND try(format($q$select network_admin_save_rate(%L, 50, 300, 800, ((now() AT TIME ZONE 'Africa/Nairobi')::date + 5), '')$q$, kvv('cPick'))) = '22023');
SELECT put('cVan', network_admin_save_vehicle_category(null,'VAN','Van','',500,2,1,false,3,'spare') ->> 'id');
SELECT chk('a first rate in the past is refused even for a category with no rate yet', try(format($q$select network_admin_save_rate(%L, 50, 300, 800, ((now() AT TIME ZONE 'Africa/Nairobi')::date - 1), 'old')$q$, kvv('cVan'))) = '22023');
SELECT chk('a rate that starts today or earlier than the one in force is refused', try(format($q$select network_admin_save_rate(%L, 50, 300, 800, ((now() AT TIME ZONE 'Africa/Nairobi')::date), 'again')$q$, kvv('cPick'))) = '22023');
SELECT put('pol', network_admin_save_policy((now() AT TIME ZONE 'Africa/Nairobi')::date,'ROUND_TRIP',1.0,3,30,true,null,false,1.3,1500,'launch policy') ->> 'id');
SELECT chk('a policy in force cannot be changed, and one in the past is refused', try($q$select network_admin_save_policy((now() AT TIME ZONE 'Africa/Nairobi')::date,'ROUND_TRIP',0.5,3,30,true,null,false,1.3,1500,'change')$q$) = '22023'
  AND try($q$select network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date - 1),'ROUND_TRIP',0.5,3,30,true,null,false,1.3,1500,'past')$q$) = '22023');
SELECT chk('bad policy values are refused', try($q$select network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'SIDEWAYS',0.5,3,30,true,null,false,1.3,1500,'r')$q$) = '22023'
  AND try($q$select network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'ROUND_TRIP',1.5,3,30,true,null,false,1.3,1500,'r')$q$) = '22023'
  AND try($q$select network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'ROUND_TRIP',0.5,0,30,true,null,false,1.3,1500,'r')$q$) = '22023'
  AND try($q$select network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'ROUND_TRIP',0.5,3,2,true,null,false,1.3,1500,'r')$q$) = '22023'
  AND try($q$select network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'ROUND_TRIP',0.5,3,30,true,null,false,0.5,1500,'r')$q$) = '22023');
SELECT put('sp1', network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'ONE_WAY_BILLED',0,3,30,true,null,false,1.3,1500,'first') ->> 'id');
SELECT put('sp2', network_admin_save_policy(((now() AT TIME ZONE 'Africa/Nairobi')::date + 9),'ROUND_TRIP',1,2,30,true,null,false,1.3,1500,'second') ->> 'id');
SELECT chk('a scheduled policy can be saved twice for the same future date and keeps one row (the second replaces the first)', kvv('sp1') = kvv('sp2')
  AND (SELECT count(*) FROM network_delivery_policies) = 2 AND (SELECT max_vehicles_per_order FROM network_delivery_policies WHERE id = kvv('sp2')::uuid) = 2);
SELECT chk('the scheduled policy does not affect today', (SELECT trip_mode FROM _net_policy_on((now() AT TIME ZONE 'Africa/Nairobi')::date)) = 'ROUND_TRIP' AND (SELECT max_vehicles_per_order FROM _net_policy_on((now() AT TIME ZONE 'Africa/Nairobi')::date)) = 3);

-- the destination pin of B1 is 18.4 km by road from the seller's yard (entered by an administrator)
SELECT as_admin(:'LOG');
SELECT chk('an administrator enters a road distance', (network_admin_set_distance(kvv('locS')::uuid, -1.1000, 36.9000, 18.4, 35, 'checked on the map') ->> 'source') = 'ADMIN');
SELECT chk('a bad distance, a bad pin and an unknown origin are refused', try(format($q$select network_admin_set_distance(%L, -1.1, 36.9, 0, null, 'r')$q$, kvv('locS'))) = '22023'
  AND try(format($q$select network_admin_set_distance(%L, 95, 36.9, 5, null, 'r')$q$, kvv('locS'))) = '22023'
  AND try($q$select network_admin_set_distance(gen_random_uuid(), -1.1, 36.9, 5, null, 'r')$q$) = '22023');

-- ============ 5. example A: 40 units at the 40-unit price, one light pickup ============
SELECT as_biz(:'B', :'BUY');
SELECT put('qA', qd(ln(kvv('oS'), 40))::text);
SELECT chk('A: goods 10,000 (40 x 250), delivery 1,956, total 11,956, 298.90 a unit',
  dn(kvv('qA')::jsonb,'goods_total') = 10000 AND dn(kvv('qA')::jsonb,'delivery_charged') = 1956 AND dn(kvv('qA')::jsonb,'landed_total') = 11956 AND dn(kvv('qA')::jsonb,'landed_per_unit') = 298.90);
SELECT chk('A: the pickup was chosen, one vehicle, 600 kg and 1.8 m3 from the shared product', kvv('qA')::jsonb #>> '{vehicle,code}' = 'PICKUP' AND (kvv('qA')::jsonb #>> '{vehicle,count}')::int = 1
  AND (kvv('qA')::jsonb #>> '{load,kg}')::numeric = 600 AND (kvv('qA')::jsonb #>> '{load,m3}')::numeric = 1.8);
SELECT chk('A: distance 18.4 km labelled as from an administrator, not estimated', (kvv('qA')::jsonb #>> '{distance,km}')::numeric = 18.4 AND kvv('qA')::jsonb #>> '{distance,source}' = 'ADMIN' AND (kvv('qA')::jsonb #>> '{distance,estimated}') = 'false');
SELECT chk('A: the price lines add up to the delivery charge', (SELECT sum((z ->> 'amount')::numeric) FROM jsonb_array_elements(kvv('qA')::jsonb #> '{delivery,lines}') z) = 1956);
SELECT chk('A: the same question twice returns the same quote (one row)', qd(ln(kvv('oS'), 40)) ->> 'quote_id' = kvv('qA')::jsonb ->> 'quote_id' AND (SELECT count(*) FROM network_delivery_quotes WHERE buyer_tenant = :'B') = 1);
SELECT chk('A: the quote is valid for the policy time', (kvv('qA')::jsonb ->> 'validity_minutes')::int = 30 AND (kvv('qA')::jsonb ->> 'expired') = 'false');
SELECT chk('A: a different quantity is a different quote', qd(ln(kvv('oS'), 41)) ->> 'quote_id' <> kvv('qA')::jsonb ->> 'quote_id');

-- ============ 6. privacy: what the buyer may and may not see ============
SELECT chk('the buyer view has no coordinates, no seller identity, no rate, no private part, no supplier-borne amount',
  kvv('qA') !~ '36\.8219' AND kvv('qA') !~ '1\.2921' AND kvv('qA') !~ 'origin' AND kvv('qA') !~ 'private' AND kvv('qA') !~ 'borne' AND kvv('qA') !~ 'rate_' AND kvv('qA') !~ 'rate_id'
  AND kvv('qA') !~ :'S' AND kvv('qA') !~ 'SECRET' AND kvv('qA') !~ 'dest_lat' AND kvv('qA') !~ 'Main yard' AND kvv('qA') !~ '"cost');
SELECT chk('the stored quote does keep the private part (for the order step later)', (SELECT snapshot ? 'private' FROM network_delivery_quotes WHERE id = (kvv('qA')::jsonb ->> 'quote_id')::uuid));
SELECT chk('the buyer can read their quote back, and it is the same view', network_get_delivery_quote((kvv('qA')::jsonb ->> 'quote_id')::uuid) ->> 'landed_total' = '11956.00'
  OR dn(network_get_delivery_quote((kvv('qA')::jsonb ->> 'quote_id')::uuid), 'landed_total') = 11956);
SELECT as_biz(:'X', :'BUY');
SELECT chk('another business cannot read it, and a made-up id looks the same', try(format($q$select network_get_delivery_quote(%L)$q$, kvv('qA')::jsonb ->> 'quote_id')) = '42501'
  AND try($q$select network_get_delivery_quote(gen_random_uuid())$q$) = '42501');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier cannot read the buyer''s quote either', try(format($q$select network_get_delivery_quote(%L)$q$, kvv('qA')::jsonb ->> 'quote_id')) = '42501');
SELECT chk('a business cannot use the buyer''s places for its own quote', try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY',%L)$q$, ln(kvv('oS2'), 1), kvv('locB'))) IN ('42501','22023'));
SELECT as_biz(:'B', :'NOPERM');
SELECT chk('without buying permission a quote is refused', try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY',%L)$q$, ln(kvv('oS'), 40), kvv('locB'))) <> 'OK');

-- ============ 7. example B and the vehicle choice ============
SELECT as_biz(:'B', :'BUY');
SELECT put('qB', qd(ln(kvv('oS'), 160))::text);
SELECT chk('B: 2,400 kg is cheaper in one truck (4,028) than three pickups (5,868)', kvv('qB')::jsonb #>> '{vehicle,code}' = 'TRUCK' AND (kvv('qB')::jsonb #>> '{vehicle,count}')::int = 1
  AND (kvv('qB')::jsonb #>> '{delivery,gross}')::numeric = 4028 AND dn(kvv('qB')::jsonb,'delivery_charged') = 4028 AND dn(kvv('qB')::jsonb,'goods_total') = 40000);
-- a bulky, light load: volume decides the vehicle count (10 units x 0.5 m3 = 5 m3 = two pickups at 3,912 each pair; one truck 4,028)
SELECT as_biz(:'S', :'SUP');
SELECT put('oBulkSet', network_set_offer_load(kvv('oBulk')::uuid, 1, 0.5)::text);
SELECT as_biz(:'B', :'BUY');
SELECT put('qBulk', qd(ln(kvv('oBulk'), 10))::text);
SELECT chk('volume decides: 5 m3 needs 2 pickups (2 x 1,956 = 3,912), still cheaper than a truck (4,028)', kvv('qBulk')::jsonb #>> '{vehicle,code}' = 'PICKUP' AND (kvv('qBulk')::jsonb #>> '{vehicle,count}')::int = 2
  AND (kvv('qBulk')::jsonb #>> '{delivery,gross}')::numeric = 3912 AND (kvv('qBulk')::jsonb #>> '{delivery,per_vehicle}')::numeric = 1956);
SELECT chk('too big for the vehicles per order gives LOAD_TOO_BIG, not a wrong number', qd(ln(kvv('oS'), 1000)) ->> 'reason' = 'LOAD_TOO_BIG');
SELECT chk('a load of exactly the maximum vehicles is allowed (500 units = 7,500 kg = 3 trucks)', (qd(ln(kvv('oS'), 500)) #>> '{vehicle,count}')::int = 3);

-- ============ 8. missing facts are named, never guessed ============
SELECT chk('an item without weight and size gives LOAD_UNKNOWN', qd(ln(kvv('oNoLoad'), 5)) ->> 'reason' = 'LOAD_UNKNOWN');
SELECT chk('a supplier with no dispatch place gives SELLER_NO_DISPATCH_POINT', network_quote_delivery(jsonb_build_array(jsonb_build_object('offer_id', kvv('oS2'), 'qty', 5)), 'DELIVERY', kvv('locB')::uuid) ->> 'reason' = 'SELLER_NO_DISPATCH_POINT');
SELECT chk('below the supplier''s minimum order the price problem is reported', qd(ln(kvv('oS'), 5)) ->> 'reason' = 'PRICE_PROBLEM');
SELECT chk('a pin with no known distance gives DISTANCE_UNAVAILABLE (estimates are off)', network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.3921, 36.8219) ->> 'reason' = 'DISTANCE_UNAVAILABLE');
SELECT chk('the places of another business cannot be used as a destination', try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY',%L)$q$, ln(kvv('oS'), 40), kvv('locS'))) = '42501');
SELECT chk('a pin outside the earth, and no destination at all, are refused', try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY',null,95,36.8)$q$, ln(kvv('oS'), 40))) = '22023'
  AND try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY')$q$, ln(kvv('oS'), 40))) = '22023');
SELECT chk('bad lines are refused (none, zero, text, too many, a made-up offer)', try($q$select network_quote_delivery('[]','DELIVERY',null,-1.3,36.8)$q$) = '22023'
  AND try($q$select network_quote_delivery('[{"offer_id":"x","qty":2}]','DELIVERY',null,-1.3,36.8)$q$) = '22023'
  AND try(format($q$select network_quote_delivery('[{"offer_id":"%s","qty":0}]','DELIVERY',null,-1.3,36.8)$q$, kvv('oS'))) = '22023'
  AND try($q$select network_quote_delivery('[{"offer_id":"00000000-0000-0000-0000-0000000000f9","qty":2}]','DELIVERY',null,-1.3,36.8)$q$) = 'P0411'
  AND try($q$select network_quote_delivery('{}','DELIVERY',null,-1.3,36.8)$q$) = '22023'
  AND try(format($q$select network_quote_delivery(%L::jsonb,'AIR',null,-1.3,36.8)$q$, ln(kvv('oS'), 40))) = '22023');
SELECT chk('one supplier per quote', try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY',%L)$q$, (ln(kvv('oS'), 40) || ln(kvv('oS2'), 5)), kvv('locB'))) = '22023');
SELECT as_biz(:'S', :'SUP');
SELECT chk('a business cannot quote its own offer', try(format($q$select network_quote_delivery(%L::jsonb,'COLLECTION')$q$, ln(kvv('oS'), 40))) = 'P0411');
SELECT as_biz(:'B', :'BUY');

-- ============ 9. the distance: cache expiry, estimates (only when the policy allows) and the service-role feed ============
SELECT put('cacheKey', (SELECT key FROM network_distance_cache LIMIT 1));
UPDATE network_distance_cache SET expires_at = now() - interval '1 day';
SELECT chk('an expired cached distance is not used', qd(ln(kvv('oS'), 42)) ->> 'reason' = 'DISTANCE_UNAVAILABLE');
UPDATE network_distance_cache SET expires_at = now() + interval '90 days';
SELECT chk('and it works again once fresh', (qd(ln(kvv('oS'), 42)) ->> 'ok') = 'true');
UPDATE network_delivery_policies SET allow_estimate_fallback = true WHERE id = kvv('pol')::uuid;
SELECT put('qEst', network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.3921, 36.8219)::text);
SELECT chk('with estimates allowed, a straight-line estimate x 1.3 is used and clearly labelled', (kvv('qEst')::jsonb #>> '{distance,estimated}') = 'true' AND kvv('qEst')::jsonb #>> '{distance,source}' = 'ESTIMATE'
  AND (kvv('qEst')::jsonb #>> '{distance,km}')::numeric BETWEEN 14.4 AND 14.6);
SELECT chk('a known distance is still preferred over an estimate', kvv('qA')::jsonb #>> '{distance,source}' = 'ADMIN' AND (qd(ln(kvv('oS'), 40)) #>> '{distance,source}') = 'ADMIN');
UPDATE network_delivery_policies SET allow_estimate_fallback = false WHERE id = kvv('pol')::uuid;
SELECT as_admin(:'LOG');
SELECT put('x', network_admin_set_distance(kvv('locS')::uuid, -1.0, 37.0, 2000, null, 'far away')::text);
SELECT as_biz(:'B', :'BUY');
SELECT chk('a distance above the longest the platform serves gives DISTANCE_NOT_SERVED', network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.0, 37.0) ->> 'reason' = 'DISTANCE_NOT_SERVED');
-- the road-distance service (Edge Function, not built) feeds the cache through the service-role functions
SELECT network_record_distance(-1.2921, 36.8219, -1.2, 36.95, 25.5, 40, 'OSRM');
SELECT chk('a provider distance is used and labelled PROVIDER', network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.2, 36.95, 'Nairobi', 'Karen') #>> '{distance,source}' = 'PROVIDER');
SELECT chk('the service functions refuse bad input', try($q$select network_record_distance(-1.2921,36.8219,-1.2,36.95,0,40,'OSRM')$q$) = '22023' AND try($q$select network_record_distance(-1.2921,36.8219,-1.2,36.95,5,40,'')$q$) = '22023');
SELECT chk('the origin lookup returns coordinates for the service only (it is closed to businesses)', (network_distance_origin(kvv('oS')::uuid) ->> 'lat')::numeric = -1.2921 AND NOT has_function_privilege('authenticated','network_distance_origin(uuid)','EXECUTE'));

-- ============ 10. example E: free delivery, borne by the supplier ============
SELECT as_biz(:'S', :'BUY' || ',settings.manage,products.manage');
SELECT chk('a bad free-delivery amount is refused', try($q$select network_set_delivery_settings(null, 0)$q$) = '22023');
SELECT chk('the supplier sets a free-delivery amount of 15,000', (network_set_delivery_settings(null, 15000) ->> 'free_delivery_threshold')::numeric = 15000);
SELECT as_biz(:'B', :'BUY');
SELECT put('qE', qd(ln(kvv('oS'), 60))::text);
SELECT chk('E: goods exactly 15,000 so delivery is free for the buyer and the total is 15,000', dn(kvv('qE')::jsonb,'goods_total') = 15000 AND dn(kvv('qE')::jsonb,'delivery_charged') = 0 AND dn(kvv('qE')::jsonb,'landed_total') = 15000 AND kvv('qE')::jsonb ->> 'delivery_free_reason' = 'SUPPLIER_PAYS');
SELECT chk('E: the 1,956 the supplier bears is stored privately and never shown to the buyer', (SELECT (snapshot #>> '{private,delivery_borne_by_supplier}')::numeric FROM network_delivery_quotes WHERE id = (kvv('qE')::jsonb ->> 'quote_id')::uuid) = 1956
  AND kvv('qE') !~ '1956' AND kvv('qE') !~ 'gross');
SELECT chk('E: just under the amount (59 units = 14,750) delivery is charged', dn(qd(ln(kvv('oS'), 59)),'delivery_charged') = 1956);
SELECT as_biz(:'S', :'BUY' || ',settings.manage');
SELECT chk('the supplier removes the free-delivery amount again', (network_set_delivery_settings(null, null) -> 'free_delivery_threshold') = 'null'::jsonb);
SELECT as_biz(:'B', :'BUY');
SELECT chk('and delivery is charged again at 15,000', dn(qd(ln(kvv('oS'), 60)),'delivery_charged') = 1956);
SELECT as_biz(:'B', :'BUY');
SELECT chk('a buyer cannot change the supplier''s delivery settings', try($q$select network_set_delivery_settings(false, null)$q$) <> 'OK');

-- ============ 11. collection and seller settings ============
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier stops allowing collection', (network_set_delivery_settings(false, null) ->> 'collection_allowed_effective') = 'false');
SELECT as_biz(:'B', :'BUY');
SELECT chk('then a collection quote says COLLECTION_NOT_ALLOWED and delivery is unaffected', network_quote_delivery(ln(kvv('oS'), 40), 'COLLECTION') ->> 'reason' = 'COLLECTION_NOT_ALLOWED' AND (qd(ln(kvv('oS'), 40)) ->> 'ok') = 'true');
SELECT as_biz(:'S', :'SUP');
SELECT chk('NULL means "use the platform default" (allowed)', (network_set_delivery_settings(null, null) ->> 'collection_allowed_effective') = 'true');
SELECT chk('the supplier sees whether delivery is priced and whether a dispatch place exists', (network_my_delivery_settings() ->> 'has_dispatch_point') = 'true' AND (network_my_delivery_settings() ->> 'delivery_priced_by_platform') = 'true');
SELECT as_biz(:'S2', :'SUP');
SELECT chk('a supplier with no dispatch place is told so', (network_my_delivery_settings() ->> 'has_dispatch_point') = 'false');

-- weight and volume of an offer
SELECT as_biz(:'S', :'SUP');
SELECT chk('an offer shows the shared product value when it has none of its own', (network_offer_load(kvv('oS')::uuid) ->> 'weight_kg')::numeric = 15 AND (network_offer_load(kvv('oS')::uuid) ->> 'offer_weight_kg') IS NULL);
SELECT chk('the seller''s own value wins', (network_set_offer_load(kvv('oS')::uuid, 20, 0.05) ->> 'weight_kg')::numeric = 20);
SELECT as_biz(:'B', :'BUY');
SELECT chk('and the quote uses it (40 x 20 kg = 800 kg)', (qd(ln(kvv('oS'), 40)) #>> '{load,kg}')::numeric = 800);
SELECT as_biz(:'S', :'SUP');
SELECT chk('removing it goes back to the shared value', (network_set_offer_load(kvv('oS')::uuid, null, null) ->> 'weight_kg')::numeric = 15);
SELECT chk('zero, negative and huge values are refused', try(format($q$select network_set_offer_load(%L, 0, 1)$q$, kvv('oS'))) = '22023' AND try(format($q$select network_set_offer_load(%L, 1, -1)$q$, kvv('oS'))) = '22023'
  AND try(format($q$select network_set_offer_load(%L, 1000000, 1)$q$, kvv('oS'))) = '22023');
SELECT as_biz(:'S2', :'SUP');
SELECT chk('a business cannot read or set another business''s offer weight', try(format($q$select network_offer_load(%L)$q$, kvv('oS'))) = '42501' AND try(format($q$select network_set_offer_load(%L,1,1)$q$, kvv('oS'))) = '42501');

-- ============ 12. example C and the adjustments ============
SELECT as_admin(:'LOG');
SELECT chk('unsupported conditions are refused (they would silently do nothing)', try($q$select network_admin_save_adjustment(null,'WAIT','Waiting','FIXED',500,'WAITING_TIME','{"threshold":0.5}',null,null,null,true,'r')$q$) = '22023'
  AND try($q$select network_admin_save_adjustment(null,'OFF','Off hours','FIXED',500,'OFF_HOURS','{}',null,null,null,true,'r')$q$) = '22023');
SELECT chk('a percentage above 100, a remote area without names and a threshold outside 0 to 1 are refused', try($q$select network_admin_save_adjustment(null,'P1','Big','PERCENT',150,'REMOTE_AREA','{"counties":["Kiambu"]}',null,null,null,true,'r')$q$) = '22023'
  AND try($q$select network_admin_save_adjustment(null,'P2','Nothing','PERCENT',10,'REMOTE_AREA','{}',null,null,null,true,'r')$q$) = '22023'
  AND try($q$select network_admin_save_adjustment(null,'P3','Heavy','FIXED',10,'HEAVY_LOAD','{"threshold":2}',null,null,null,true,'r')$q$) = '22023'
  AND try($q$select network_admin_save_adjustment(null,'P4','Heavy','FIXED',10,'HEAVY_LOAD','{}',null,null,null,true,'r')$q$) = '22023'
  AND try($q$select network_admin_save_adjustment(null,'P5','Names','PERCENT',10,'REMOTE_AREA','{"counties":[1,2]}',null,null,null,true,'r')$q$) = '22023');
SELECT put('adjR', network_admin_save_adjustment(null,'REMOTE_KIAMBU','Remote area','PERCENT',15,'REMOTE_AREA','{"counties":["Kiambu"]}',null,null,null,true,'remote area surcharge') ->> 'id');
SELECT chk('a duplicate adjustment code is refused', try($q$select network_admin_save_adjustment(null,'REMOTE_KIAMBU','Again','PERCENT',5,'REMOTE_AREA','{"counties":["Nyeri"]}',null,null,null,true,'r')$q$) = '22023');
SELECT as_biz(:'B', :'BUY');
SELECT put('qC', qd(ln(kvv('oS'), 40))::text);
SELECT chk('C: a 15% remote-area charge makes delivery 2,249.40 and the total 12,249.40', dn(kvv('qC')::jsonb,'delivery_charged') = 2249.40 AND dn(kvv('qC')::jsonb,'landed_total') = 12249.40);
SELECT chk('C: the buyer sees the delivery and the remote-area line as separate lines', (SELECT count(*) FROM jsonb_array_elements(kvv('qC')::jsonb #> '{delivery,lines}')) = 2
  AND EXISTS (SELECT 1 FROM jsonb_array_elements(kvv('qC')::jsonb #> '{delivery,lines}') z WHERE z ->> 'label' = 'Remote area' AND (z ->> 'amount')::numeric = 293.40));
SELECT chk('the match ignores case, and a place outside the list gets no charge (known pin, 51 km round trip = 2,595)',
  dn(network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.2, 36.95, 'kiambu', null),'delivery_charged') = 2984.25
  AND dn(network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.2, 36.95, 'Nairobi', null),'delivery_charged') = 2595);
SELECT as_admin(:'LOG');
SELECT put('adjH', network_admin_save_adjustment(null,'HEAVY','Heavy load','FIXED',100,'HEAVY_LOAD','{"threshold":0.8}',kvv('cPick')::uuid,null,null,true,'heavy loads') ->> 'id');
SELECT as_biz(:'B', :'BUY');
SELECT chk('a heavy pickup load (900 of 1,000 kg) adds the fixed 100; 600 kg does not', dn(qd(ln(kvv('oS'), 60)),'delivery_charged') = 2349.40 AND dn(qd(ln(kvv('oS'), 40)),'delivery_charged') = 2249.40);
SELECT as_admin(:'LOG');
SELECT chk('an administrator switches both off', (network_admin_save_adjustment(kvv('adjR')::uuid,'REMOTE_KIAMBU','Remote area','PERCENT',15,'REMOTE_AREA','{"counties":["Kiambu"]}',null,null,null,false,'paused') ->> 'is_active') = 'false'
  AND (network_admin_save_adjustment(kvv('adjH')::uuid,'HEAVY','Heavy load','FIXED',100,'HEAVY_LOAD','{"threshold":0.8}',kvv('cPick')::uuid,null,null,false,'paused') ->> 'is_active') = 'false');
SELECT as_biz(:'B', :'BUY');
SELECT chk('and delivery is back to 1,956', dn(qd(ln(kvv('oS'), 40)),'delivery_charged') = 1956);

-- ============ 13. rates are dated: nothing is edited in place ============
SELECT as_admin(:'LOG');
SELECT put('rP2', network_admin_save_rate(kvv('cPick')::uuid, 50, 350, 900, (now() AT TIME ZONE 'Africa/Nairobi')::date + 3, 'next quarter') ->> 'id');
SELECT chk('the rate in force is closed on the new start date, not edited', (SELECT effective_to FROM network_vehicle_rates WHERE id = kvv('rPick')::uuid) = (now() AT TIME ZONE 'Africa/Nairobi')::date + 3
  AND (SELECT rate_per_km FROM network_vehicle_rates WHERE id = kvv('rPick')::uuid) = 45);
SELECT as_biz(:'B', :'BUY');
SELECT chk('today still uses the old rate', dn(qd(ln(kvv('oS'), 40)),'delivery_charged') = 1956);
SELECT as_admin(:'LOG');
SELECT put('rP3', network_admin_save_rate(kvv('cPick')::uuid, 55, 400, 1000, (now() AT TIME ZONE 'Africa/Nairobi')::date + 3, 'replaces the scheduled one') ->> 'id');
SELECT chk('a scheduled rate that has not started is replaced and kept for history', (SELECT superseded_by FROM network_vehicle_rates WHERE id = kvv('rP2')::uuid) = kvv('rP3')::uuid);
SELECT chk('no gap: the rate in force now runs right up to the new one', (SELECT effective_to FROM network_vehicle_rates WHERE id = kvv('rPick')::uuid) = (SELECT effective_from FROM network_vehicle_rates WHERE id = kvv('rP3')::uuid));
SELECT put('rP4', network_admin_save_rate(kvv('cPick')::uuid, 60, 450, 1100, (now() AT TIME ZONE 'Africa/Nairobi')::date + 6, 'a later change') ->> 'id');
SELECT chk('a later rate chains on: each row ends where the next begins, no gap and no overlap', (SELECT effective_to FROM network_vehicle_rates WHERE id = kvv('rP3')::uuid) = (SELECT effective_from FROM network_vehicle_rates WHERE id = kvv('rP4')::uuid)
  AND (SELECT superseded_by FROM network_vehicle_rates WHERE id = kvv('rP3')::uuid) IS NULL);
SELECT chk('the admin list shows only live rates (three for the pickup, the replaced one is hidden)', (SELECT count(*) FROM jsonb_array_elements(network_admin_logistics() -> 'rates') r WHERE r ->> 'category' = 'PICKUP') = 3);
SELECT chk('two live rates cannot overlap, even by direct insert', try(format($q$insert into network_vehicle_rates (vehicle_category_id, rate_per_km, base_fee, min_charge, effective_from) values (%L, 1, 1, 1, current_date + 1)$q$, kvv('cPick'))) <> 'OK');
SELECT as_biz(:'B', :'BUY');
SELECT chk('today still uses the old rate after the second change', dn(qd(ln(kvv('oS'), 40)),'delivery_charged') = 1956);

-- ============ 14. policy checks, expiry, daily cap ============
UPDATE network_delivery_policies SET min_goods_value_for_delivery = 20000 WHERE id = kvv('pol')::uuid;
SELECT chk('below the minimum goods value delivery says BELOW_MIN_GOODS (collection is still allowed)', qd(ln(kvv('oS'), 40)) ->> 'reason' = 'BELOW_MIN_GOODS' AND (network_quote_delivery(ln(kvv('oS'), 40), 'COLLECTION') ->> 'ok') = 'true');
UPDATE network_delivery_policies SET min_goods_value_for_delivery = NULL WHERE id = kvv('pol')::uuid;
UPDATE network_delivery_policies SET trip_mode = 'ONE_WAY_BILLED' WHERE id = kvv('pol')::uuid;
SELECT chk('one-way billing counts the distance once (300 + 45 x 18.4 = 1,128)', dn(qd(ln(kvv('oS'), 40)),'delivery_charged') = 1128);
UPDATE network_delivery_policies SET trip_mode = 'ROUND_TRIP' WHERE id = kvv('pol')::uuid;
UPDATE network_delivery_quotes SET expires_at = now() - interval '1 minute' WHERE id = (kvv('qA')::jsonb ->> 'quote_id')::uuid;
SELECT chk('an expired quote is shown as expired', (network_get_delivery_quote((kvv('qA')::jsonb ->> 'quote_id')::uuid) ->> 'expired') = 'true');
SELECT chk('asking again after expiry gives a fresh quote', qd(ln(kvv('oS'), 40)) ->> 'quote_id' <> kvv('qA')::jsonb ->> 'quote_id');
SELECT as_biz(:'X', :'BUY');
SELECT chk('a pin works for a business with no saved place', (network_quote_delivery(ln(kvv('oS'), 40), 'DELIVERY', null, -1.1, 36.9, 'Kiambu', 'Ruiru') ->> 'ok') = 'true');
INSERT INTO network_delivery_quotes (buyer_tenant, supplier_tenant, request_hash, snapshot, landed_total, expires_at)
  SELECT :'X', :'S', 'seed' || g, '{}', 1, now() + interval '1 hour' FROM generate_series(1, 200) g;
SELECT chk('after 200 quotes in a day the buyer is stopped (22023)', try(format($q$select network_quote_delivery(%L::jsonb,'DELIVERY',null,-1.1,36.9,'Kiambu','Ruiru')$q$, ln(kvv('oS'), 41))) = '22023');

-- ============ 15. nothing outside the quote changed; audit ============
SELECT chk('the earlier price rule is untouched: 40 units still price at the 40-unit break', (SELECT unit_price FROM _net_price_for(kvv('oS')::uuid, :'B'::uuid, 40, (now() AT TIME ZONE 'Africa/Nairobi')::date)) = 250);
SELECT chk('every administrator change left an audit row with a reason', (SELECT count(*) FROM network_audit_log WHERE action IN ('ADMIN_RATE_SAVED','ADMIN_POLICY_SAVED','ADMIN_ADJUSTMENT_SAVED','ADMIN_VEHICLE_CATEGORY_SAVED','ADMIN_DISTANCE_SET','ADMIN_PRODUCT_LOAD_SET')
  AND length(reason) >= 3) >= 18);
SELECT chk('a rate change records the rows before and after', EXISTS (SELECT 1 FROM network_audit_log WHERE action = 'ADMIN_RATE_SAVED' AND before_value IS NOT NULL AND after_value IS NOT NULL));
SELECT chk('the audit log names the administrator', NOT EXISTS (SELECT 1 FROM network_audit_log WHERE action LIKE 'ADMIN\_%' AND admin_user IS NULL));
