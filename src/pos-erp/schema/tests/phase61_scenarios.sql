-- Scenarios for phase61 (shipments and dispatch milestones) on a SCRATCH database (run by phase61_run.sh). Results land in t_res.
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
GRANT EXECUTE ON FUNCTION chk(text, boolean), try(text), trym(text), kvv(text), put(text, text), as_biz(text, text, text), as_admin(text), ln(text, numeric) TO PUBLIC;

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


CREATE FUNCTION today_n() RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'Africa/Nairobi')::date $$;
CREATE FUNCTION ord(p_ref text, p_method text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT network_submit_order(p_ref, jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 10)), p_method, CASE WHEN p_method = 'DELIVERY' THEN 'Kikuyu town' END, null, null) $$;
GRANT EXECUTE ON FUNCTION today_n(), ord(text, text) TO PUBLIC;

-- orders: D = delivery, dispatched; D2 = delivery, dispatched (a second order); C = collection, dispatched; P = delivery, still awaiting confirmation; X = delivery, cancelled
SELECT as_biz(:'B', :'BUY');
SELECT put('oD', ord('P61-ORD-D0001','DELIVERY') ->> 'order_id');
SELECT put('oD2', ord('P61-ORD-D0002','DELIVERY') ->> 'order_id');
SELECT put('oC', ord('P61-ORD-C0001','COLLECTION') ->> 'order_id');
SELECT put('oP', ord('P61-ORD-P0001','DELIVERY') ->> 'order_id');
SELECT put('oX', ord('P61-ORD-X0001','DELIVERY') ->> 'order_id');
SELECT as_biz(:'S', :'SUP');
SELECT network_confirm_order(kvv(k)::uuid, 'P61-CNF-' || k) FROM unnest(ARRAY['oD','oD2','oC','oX']) k;
SELECT network_dispatch_order(kvv(k)::uuid, 'P61-DSP-' || k) FROM unnest(ARRAY['oD','oD2','oC']) k;
SELECT network_cancel_order(kvv('oX')::uuid, 'SUPPLIER', 'out of stock');

-- ============ 1. locks, grants, history ============
SELECT chk('both tables are locked', (SELECT count(*) FROM pg_class WHERE relname IN ('network_shipments','network_shipment_events') AND relrowsecurity) = 2
  AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['network_shipments','network_shipment_events']) t, unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r, t, p)));
SELECT chk('the three API functions: signed-in yes, visitors no; the history writer is closed', (SELECT bool_and(has_function_privilege('authenticated', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE'))
  FROM unnest(ARRAY['network_add_shipment(uuid,text,text,text,text,date,text)','network_update_shipment(uuid,text,text)','network_order_shipments(uuid)']) f)
  AND NOT has_function_privilege('authenticated', '_net_ship_event(uuid,uuid,uuid,text,jsonb)', 'EXECUTE'));

-- ============ 2. recording a trip ============
SELECT as_biz(:'S', :'SUP');
SELECT put('sh1', network_add_shipment(kvv('oD')::uuid, 'P61-SHP-00001', 'KDA 123A Isuzu', 'Peter Kamau', '0712 345 678', today_n() + 1, 'Call at the gate') ->> 'shipment_id');
SELECT chk('a trip is recorded as number 1, status DISPATCHED', (SELECT shipment_no = 1 AND status = 'DISPATCHED' AND vehicle_label = 'KDA 123A Isuzu' AND driver_phone = '0712 345 678' FROM network_shipments WHERE id = kvv('sh1')::uuid));
SELECT chk('retrying with the same reference returns the same trip, not a second', network_add_shipment(kvv('oD')::uuid, 'P61-SHP-00001', 'KDA 123A Isuzu', 'Peter Kamau', '0712 345 678', today_n() + 1, 'Call at the gate') ->> 'shipment_id' = kvv('sh1')
  AND (SELECT count(*) FROM network_shipments WHERE order_id = kvv('oD')::uuid) = 1);
SELECT put('sh2', network_add_shipment(kvv('oD')::uuid, 'P61-SHP-00002', 'KDB 456B', null, null, null, null) ->> 'shipment_id');
SELECT chk('a second trip on the same order is number 2 (driver and date are optional)', (SELECT shipment_no = 2 AND driver_name IS NULL AND expected_date IS NULL FROM network_shipments WHERE id = kvv('sh2')::uuid));
SELECT chk('each new trip starts its history with one DISPATCHED event', (SELECT count(*) FROM network_shipment_events WHERE event = 'DISPATCHED') = 2);

-- ============ 3. what is refused ============
SELECT chk('an order that has not been sent yet is refused (P0413)', try(format($q$select network_add_shipment(%L,'P61-SHP-00003','KDA 1')$q$, kvv('oP'))) = 'P0413');
SELECT chk('a collection order has no trip (22023)', try(format($q$select network_add_shipment(%L,'P61-SHP-00004','KDA 1')$q$, kvv('oC'))) = '22023');
SELECT chk('a cancelled order is refused (P0413)', try(format($q$select network_add_shipment(%L,'P61-SHP-00005','KDA 1')$q$, kvv('oX'))) = 'P0413');
SELECT chk('no vehicle, a one-letter vehicle and a very long one are refused (22023)', try(format($q$select network_add_shipment(%L,'P61-SHP-00006','')$q$, kvv('oD2'))) = '22023'
  AND try(format($q$select network_add_shipment(%L,'P61-SHP-00007','K')$q$, kvv('oD2'))) = '22023' AND try(format($q$select network_add_shipment(%L,'P61-SHP-00008',%L)$q$, kvv('oD2'), repeat('K', 61))) = '22023');
SELECT chk('a bad phone, a one-letter driver, a past date and a long note are refused (22023)', try(format($q$select network_add_shipment(%L,'P61-SHP-00009','KDA 1','Jo','07x')$q$, kvv('oD2'))) = '22023'
  AND try(format($q$select network_add_shipment(%L,'P61-SHP-00010','KDA 1','J')$q$, kvv('oD2'))) = '22023'
  AND try(format($q$select network_add_shipment(%L,'P61-SHP-00011','KDA 1',null,null,today_n() - 1)$q$, kvv('oD2'))) = '22023'
  AND try(format($q$select network_add_shipment(%L,'P61-SHP-00012','KDA 1',null,null,null,%L)$q$, kvv('oD2'), repeat('n', 301))) = '22023');
SELECT chk('none of those created a trip', (SELECT count(*) FROM network_shipments WHERE order_id = kvv('oD2')::uuid) = 0);
SELECT network_add_shipment(kvv('oD2')::uuid, 'P61-SHP-L' || lpad(g::text, 4, '0'), 'KDA ' || g) FROM generate_series(1, 10) g;
SELECT chk('at most 10 trips on one order: ten are accepted, the eleventh is refused', (SELECT count(*) FROM network_shipments WHERE order_id = kvv('oD2')::uuid) = 10
  AND try(format($q$select network_add_shipment(%L,'P61-SHP-L0011','KDA 11')$q$, kvv('oD2'))) = '22023');
SELECT as_biz(:'B', :'BUY');
SELECT chk('the buyer cannot record a trip (42501)', try(format($q$select network_add_shipment(%L,'P61-SHP-00013','KDA 1')$q$, kvv('oD'))) = '42501');
SELECT as_biz(:'X', :'SUP');
SELECT chk('another business cannot (42501)', try(format($q$select network_add_shipment(%L,'P61-SHP-00014','KDA 1')$q$, kvv('oD'))) = '42501');
SELECT as_biz(:'S', :'NOPERM');
SELECT chk('without the sales permission nobody can (42501)', try(format($q$select network_add_shipment(%L,'P61-SHP-00015','KDA 1')$q$, kvv('oD'))) = '42501');

-- ============ 4. milestones: forward only ============
SELECT as_biz(:'S', :'SUP');
SELECT chk('DISPATCHED -> IN_TRANSIT', network_update_shipment(kvv('sh1')::uuid, 'IN_TRANSIT', 'left the yard') ->> 'status' = 'IN_TRANSIT');
SELECT chk('the same step again is a harmless no-op with no new event', (network_update_shipment(kvv('sh1')::uuid, 'IN_TRANSIT') ->> 'duplicate') = 'true'
  AND (SELECT count(*) FROM network_shipment_events WHERE shipment_id = kvv('sh1')::uuid) = 2);
SELECT chk('going back is refused (P0413)', try(format($q$select network_update_shipment(%L,'IN_TRANSIT')$q$, kvv('sh2'))) = 'OK' AND try(format($q$select network_update_shipment(%L,'ARRIVED')$q$, kvv('sh2'))) = 'OK'
  AND try(format($q$select network_update_shipment(%L,'IN_TRANSIT')$q$, kvv('sh2'))) = 'P0413');
SELECT chk('skipping a step is refused: a trip still DISPATCHED cannot be ARRIVED or OUT_FOR_DELIVERY (P0413)', (SELECT try(format($q$select network_update_shipment(%L,'ARRIVED')$q$, id)) = 'P0413' AND try(format($q$select network_update_shipment(%L,'OUT_FOR_DELIVERY')$q$, id)) = 'P0413'
  FROM network_shipments WHERE order_id = kvv('oD2')::uuid AND shipment_no = 1));
SELECT chk('IN_TRANSIT can go straight to OUT_FOR_DELIVERY', network_update_shipment(kvv('sh1')::uuid, 'OUT_FOR_DELIVERY', 'nearly there') ->> 'status' = 'OUT_FOR_DELIVERY');
SELECT chk('nothing can follow OUT_FOR_DELIVERY, and there is no DELIVERED step (P0413 / 22023)', try(format($q$select network_update_shipment(%L,'ARRIVED')$q$, kvv('sh1'))) = 'P0413'
  AND try(format($q$select network_update_shipment(%L,'DELIVERED')$q$, kvv('sh1'))) = '22023' AND try(format($q$select network_update_shipment(%L,'DISPATCHED')$q$, kvv('sh1'))) = '22023');
SELECT chk('a made-up trip is refused (42501)', try($q$select network_update_shipment(gen_random_uuid(),'IN_TRANSIT')$q$) = '42501');
SELECT chk('a long note is refused (22023)', try(format($q$select network_update_shipment(%L,'ARRIVED',%L)$q$, kvv('sh2'), repeat('x', 301))) = '22023');
SELECT chk('ARRIVED then OUT_FOR_DELIVERY on the second trip', network_update_shipment(kvv('sh2')::uuid, 'OUT_FOR_DELIVERY') ->> 'status' = 'OUT_FOR_DELIVERY');
SELECT as_biz(:'B', :'BUY');
SELECT chk('the buyer cannot move a trip (42501)', try(format($q$select network_update_shipment(%L,'IN_TRANSIT')$q$, (SELECT id FROM network_shipments WHERE order_id = kvv('oD2')::uuid AND shipment_no = 1))) = '42501');
SELECT as_biz(:'X', :'SUP');
SELECT chk('another business cannot move a trip (42501)', try(format($q$select network_update_shipment(%L,'IN_TRANSIT')$q$, (SELECT id FROM network_shipments WHERE order_id = kvv('oD2')::uuid AND shipment_no = 1))) = '42501');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier moves the first trip of the other order', network_update_shipment((SELECT id FROM network_shipments WHERE order_id = kvv('oD2')::uuid AND shipment_no = 1), 'IN_TRANSIT') ->> 'status' = 'IN_TRANSIT');

-- ============ 5. history cannot be changed ============
SELECT chk('history rows cannot be edited or deleted, even directly', try($q$update network_shipment_events set event = 'X'$q$) = '42501' AND try($q$delete from network_shipment_events$q$) = '42501');
SELECT chk('the history of the first trip reads: DISPATCHED, IN_TRANSIT, OUT_FOR_DELIVERY', (SELECT string_agg(event, ',' ORDER BY created_at, id) FROM network_shipment_events WHERE shipment_id = kvv('sh1')::uuid) = 'DISPATCHED,IN_TRANSIT,OUT_FOR_DELIVERY');

-- ============ 6. who can read ============
SELECT as_biz(:'B', :'BUY');
SELECT put('vB', network_order_shipments(kvv('oD')::uuid)::text);
SELECT chk('the buyer sees both trips with vehicle, driver, date, note and history', jsonb_array_length(kvv('vB')::jsonb) = 2 AND kvv('vB')::jsonb #>> '{0,vehicle}' = 'KDA 123A Isuzu' AND kvv('vB')::jsonb #>> '{0,driver_name}' = 'Peter Kamau'
  AND kvv('vB')::jsonb #>> '{0,driver_phone}' = '0712 345 678' AND kvv('vB')::jsonb #>> '{0,status}' = 'OUT_FOR_DELIVERY' AND jsonb_array_length(kvv('vB')::jsonb #> '{0,events}') = 3 AND kvv('vB')::jsonb #>> '{0,note}' = 'Call at the gate');
SELECT chk('the buyer''s view has no business ids, no staff ids, no costs, no SKU', kvv('vB') !~ :'S' AND kvv('vB') !~ 'created_by' AND kvv('vB') !~ 'actor' AND kvv('vB') !~ 'SECRET' AND kvv('vB') !~ 'cost');
SELECT chk('the buyer sees an order with no trips as an empty list', network_order_shipments(kvv('oP')::uuid) = '[]'::jsonb);
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier sees the same trips and which events were theirs', jsonb_array_length(network_order_shipments(kvv('oD')::uuid)) = 2 AND (network_order_shipments(kvv('oD')::uuid) #>> '{0,events,1,by_me}') = 'true');
SELECT as_biz(:'X', :'BUY');
SELECT chk('another business cannot read them (42501)', try(format($q$select network_order_shipments(%L)$q$, kvv('oD'))) = '42501');
SELECT as_biz(:'B', :'NOPERM');
SELECT chk('without any order permission nobody can read them (42501)', try(format($q$select network_order_shipments(%L)$q$, kvv('oD'))) = '42501');
SELECT as_biz(:'B', :'BUY');
SELECT chk('the ordinary order view carries no driver or vehicle', network_get_order(kvv('oD')::uuid)::text !~ 'Peter' AND network_get_order(kvv('oD')::uuid)::text !~ 'KDA 123A' AND network_get_order(kvv('oD')::uuid)::text !~ '0712');

-- ============ 7. when the order changes ============
SELECT chk('the buyer raises a problem on the order', network_dispute_order(kvv('oD2')::uuid, 'wrong goods') ->> 'status' = 'DISPUTED');
SELECT as_biz(:'S', :'SUP');
SELECT chk('a disputed order''s trips can no longer be moved (P0413), but can still be read', try(format($q$select network_update_shipment(%L,'OUT_FOR_DELIVERY')$q$, (SELECT id FROM network_shipments WHERE order_id = kvv('oD2')::uuid AND shipment_no = 1))) = 'P0413'
  AND jsonb_array_length(network_order_shipments(kvv('oD2')::uuid)) = 10);
SELECT chk('dispatching more goods later does not disturb the trips', (SELECT count(*) FROM network_shipments) = 12);
