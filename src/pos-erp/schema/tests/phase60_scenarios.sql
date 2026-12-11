-- Scenarios for phase60 (delivery quote on the order) on a SCRATCH database (run by phase60_run.sh). Results land in t_res.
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
SELECT put('oS', network_publish_offer(:'C1','SHOW',300,10,true,true,'{}',2,50,null, kvv('np')::uuid, '[{"min_qty":10,"unit_price":280},{"min_qty":40,"unit_price":250}]') ->> 'offer_id');
SELECT put('oBulk', network_publish_offer(:'C2','SHOW',100,1,true,true,'{}',2,0,null, null, null) ->> 'offer_id');
SELECT put('oNoLoad', network_publish_offer(:'C3','SHOW',50,1,true,true,'{}',2,0,null, null, null) ->> 'offer_id');
SELECT as_biz(:'S2', :'SUP');
SELECT put('oS2', network_publish_offer(:'E1','SHOW',100,1,true,true,'{}',2,0,null, null, null) ->> 'offer_id');


-- delivery set-up (through the administrator API), the same numbers as the blueprint example: 18.4 km round trip, pickup 300 + 45/km (min 800), truck 900 + 85/km (min 2500)
SELECT as_admin(:'CAT');
SELECT network_admin_set_product_load(kvv('np')::uuid, 15, 0.045, 'carton weights');
SELECT as_admin(:'LOG');
SELECT put('cPick', network_admin_save_vehicle_category(null,'PICKUP','Pickup','',1000,3,1,true,1,'launch') ->> 'id');
SELECT put('cTruck', network_admin_save_vehicle_category(null,'TRUCK','Small truck','',3000,12,1,true,2,'launch') ->> 'id');
SELECT network_admin_save_rate(kvv('cPick')::uuid, 45, 300, 800, (now() AT TIME ZONE 'Africa/Nairobi')::date, 'launch');
SELECT network_admin_save_rate(kvv('cTruck')::uuid, 85, 900, 2500, (now() AT TIME ZONE 'Africa/Nairobi')::date, 'launch');
SELECT network_admin_save_policy((now() AT TIME ZONE 'Africa/Nairobi')::date,'ROUND_TRIP',1.0,3,30,true,null,false,1.3,1500,'launch');
SELECT network_admin_set_distance(kvv('locS')::uuid, -1.1000, 36.9000, 18.4, 35, 'checked');
SELECT as_biz(:'B', :'BUY');
CREATE FUNCTION qd(p_lines jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT network_quote_delivery(p_lines, 'DELIVERY', kvv('locB')::uuid) $$;
GRANT EXECUTE ON FUNCTION qd(jsonb) TO PUBLIC;
CREATE FUNCTION oq(p_ref text, p_lines jsonb, p_quote text, p_expected numeric DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT network_submit_order_quoted(p_ref, (SELECT jsonb_agg(jsonb_build_object('offer_id', e ->> 'offer_id', 'quantity', (e ->> 'qty')::numeric)) FROM jsonb_array_elements(p_lines) e), p_quote::uuid, 'Kikuyu town, Main St', 'call me', p_expected) $$;
GRANT EXECUTE ON FUNCTION oq(text, jsonb, text, numeric) TO PUBLIC;
CREATE FUNCTION orders_now() RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM network_orders $$;
GRANT EXECUTE ON FUNCTION orders_now() TO PUBLIC;

-- ============ 1. locks, grants, shape ============
SELECT chk('the new table is locked', (SELECT relrowsecurity FROM pg_class WHERE relname = 'network_order_delivery')
  AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r, 'network_order_delivery', p)));
SELECT chk('the core is closed to businesses and visitors', NOT has_function_privilege('authenticated','_net_submit_order_core(text,jsonb,text,text,text,numeric,uuid)','EXECUTE') AND NOT has_function_privilege('anon','_net_submit_order_core(text,jsonb,text,text,text,numeric,uuid)','EXECUTE'));
SELECT chk('the three public functions: signed-in yes, visitors no', (SELECT bool_and(has_function_privilege('authenticated', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE'))
  FROM unnest(ARRAY['network_submit_order(text,jsonb,text,text,text,numeric)','network_submit_order_quoted(text,jsonb,uuid,text,text,numeric)','network_order_delivery_view(uuid)']) f));
SELECT chk('one function of each name (no overload ambiguity)', (SELECT count(*) FROM pg_proc WHERE proname IN ('network_submit_order','network_submit_order_quoted','network_order_delivery_view')) = 3);

-- ============ 2. an order WITHOUT a quote is exactly what it was ============
SELECT put('oldOrder', network_submit_order('P60-OLD-00001', jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 40)), 'DELIVERY', 'Kikuyu town', 'plain', null) ->> 'order_id');
SELECT chk('an old-style delivery order still uses the supplier''s flat fee (50): total 10,050', (SELECT delivery_fee = 50 AND total = 10050 AND delivery_quote_id IS NULL FROM network_orders WHERE id = kvv('oldOrder')::uuid));
SELECT chk('retrying it gives the same order, not a second', (network_submit_order('P60-OLD-00001', jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 40)), 'DELIVERY', 'Kikuyu town', 'plain', null) ->> 'order_id') = kvv('oldOrder') AND orders_now() = 1);
SELECT chk('its idempotency hash is the one phase56 computed (a retry across the upgrade still matches)',
  (SELECT request_hash FROM pos_client_ops WHERE client_reference = 'P60-OLD-00001') = md5(concat_ws('|', jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 40))::text, 'DELIVERY', 'Kikuyu town', 'plain', '')));
SELECT put('colOrder', network_submit_order('P60-COL-00001', jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 40)), 'COLLECTION', null, null, null) ->> 'order_id');
SELECT chk('a collection order is unchanged (no delivery fee)', (SELECT delivery_fee = 0 AND total = 10000 FROM network_orders WHERE id = kvv('colOrder')::uuid));
SELECT chk('no delivery record exists for orders without a quote', NOT EXISTS (SELECT 1 FROM network_order_delivery));

-- ============ 3. example A as an order ============
SELECT put('qA', qd(ln(kvv('oS'), 40))::text);
SELECT put('ordA', oq('P60-QUO-00001', ln(kvv('oS'), 40), kvv('qA')::jsonb ->> 'quote_id', 11956)::text);
SELECT chk('the quoted order carries the platform delivery charge: delivery 1,956, total 11,956', (SELECT delivery_fee = 1956 AND subtotal = 10000 AND total = 11956 AND delivery_quote_id = (kvv('qA')::jsonb ->> 'quote_id')::uuid AND status = 'AWAITING_CONFIRMATION'
  FROM network_orders WHERE id = (kvv('ordA')::jsonb ->> 'order_id')::uuid));
SELECT chk('the result says so too', (kvv('ordA')::jsonb ->> 'total')::numeric = 11956 AND (kvv('ordA')::jsonb ->> 'delivery_charged')::numeric = 1956);
SELECT chk('a copy of the quote is kept on the order, with the private part', (SELECT snapshot ? 'private' AND delivery_charged = 1956 AND delivery_borne_by_supplier = 0 FROM network_order_delivery WHERE order_id = (kvv('ordA')::jsonb ->> 'order_id')::uuid));
UPDATE network_delivery_quotes SET expires_at = now() - interval '1 minute' WHERE id = (kvv('qA')::jsonb ->> 'quote_id')::uuid;
SELECT chk('retrying with the same reference after the quote has expired returns the same order (no P0414, no second order)',
  (oq('P60-QUO-00001', ln(kvv('oS'), 40), kvv('qA')::jsonb ->> 'quote_id', 11956) ->> 'order_id') = kvv('ordA')::jsonb ->> 'order_id' AND orders_now() = 3);

-- ============ 4. a quote must fit the order (P0414) and nothing is created when it does not ============
SELECT chk('an expired quote is refused with P0414', try(format($q$select oq('P60-QUO-00002', %L::jsonb, %L)$q$, ln(kvv('oS'), 40), kvv('qA')::jsonb ->> 'quote_id')) = 'P0414');
SELECT put('qB', qd(ln(kvv('oS'), 41))::text);
SELECT chk('a quote already used for an order is refused with P0414', (SELECT 1) = 1 AND try(format($q$select oq('P60-QUO-00003', %L::jsonb, %L)$q$, ln(kvv('oS'), 40), kvv('qA')::jsonb ->> 'quote_id')) = 'P0414');
SELECT chk('different quantities from the quote are refused with P0414', try(format($q$select oq('P60-QUO-00004', %L::jsonb, %L)$q$, ln(kvv('oS'), 42), kvv('qB')::jsonb ->> 'quote_id')) = 'P0414');
SELECT chk('a different item from the quote is refused with P0414', try(format($q$select oq('P60-QUO-00005', %L::jsonb, %L)$q$, ln(kvv('oBulk'), 41), kvv('qB')::jsonb ->> 'quote_id')) = 'P0414');
SELECT chk('a made-up quote is refused with P0414', try(format($q$select oq('P60-QUO-00006', %L::jsonb, gen_random_uuid()::text)$q$, ln(kvv('oS'), 41))) = 'P0414');
SELECT chk('no quote at all is refused (22023)', try(format($q$select network_submit_order_quoted('P60-QUO-00007', %L::jsonb, null, 'addr', null, null)$q$, jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 41)))) = '22023');
SELECT chk('no address is refused (22023)', try(format($q$select network_submit_order_quoted('P60-QUO-00008', %L::jsonb, %L, '', null, null)$q$, jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', 41)), kvv('qB')::jsonb ->> 'quote_id')) = '22023');
SELECT chk('a wrong expected total is refused with P0410 and the quote stays unused', try(format($q$select oq('P60-QUO-00009', %L::jsonb, %L, 11000)$q$, ln(kvv('oS'), 41), kvv('qB')::jsonb ->> 'quote_id')) = 'P0410'
  AND NOT EXISTS (SELECT 1 FROM network_order_delivery WHERE quote_id = (kvv('qB')::jsonb ->> 'quote_id')::uuid));
SELECT chk('none of those refusals created an order', orders_now() = 3);
SELECT as_biz(:'X', :'BUY');
SELECT chk('another business cannot use the buyer''s quote (P0414)', try(format($q$select oq('P60-QUO-00010', %L::jsonb, %L)$q$, ln(kvv('oS'), 41), kvv('qB')::jsonb ->> 'quote_id')) = 'P0414');
SELECT as_biz(:'B', :'BUY');
-- the goods got cheaper after the quote: the quote no longer describes the order
UPDATE network_offer_price_breaks SET unit_price = 240 WHERE offer_id = kvv('oS')::uuid AND min_qty = 40;
SELECT chk('goods that cost something else than at quote time are refused with P0414', try(format($q$select oq('P60-QUO-00011', %L::jsonb, %L)$q$, ln(kvv('oS'), 41), kvv('qB')::jsonb ->> 'quote_id')) = 'P0414');
UPDATE network_offer_price_breaks SET unit_price = 250 WHERE offer_id = kvv('oS')::uuid AND min_qty = 40;
SELECT put('ordB', oq('P60-QUO-00012', ln(kvv('oS'), 41), kvv('qB')::jsonb ->> 'quote_id', 10250 + 1956)::text);
SELECT chk('with prices back, the same quote is accepted: 41 x 250 + 1,956 = 12,206', (SELECT total = 12206 AND delivery_fee = 1956 FROM network_orders WHERE id = (kvv('ordB')::jsonb ->> 'order_id')::uuid));
SELECT chk('a second order cannot reuse it even by direct insert (unique index)', try(format($q$insert into network_order_delivery (order_id, quote_id, buyer_tenant, supplier_tenant, snapshot, delivery_charged) values (%L, %L, %L, %L, '{}', 0)$q$,
  kvv('oldOrder'), kvv('qB')::jsonb ->> 'quote_id', :'B', :'S')) <> 'OK');

-- each guard on its own (a quote that is otherwise fine)
SELECT chk('a used quote that is still valid and matches is refused with P0414 (one quote, one order)', try(format($q$select oq('P60-QUO-00014', %L::jsonb, %L)$q$, ln(kvv('oS'), 41), kvv('qB')::jsonb ->> 'quote_id')) = 'P0414');
SELECT put('qF', qd(ln(kvv('oS'), 40))::text);
SELECT chk('other items with the SAME goods total as the quote are still refused (P0414): 100 x 100 = 10,000', try(format($q$select oq('P60-QUO-00015', %L::jsonb, %L)$q$, ln(kvv('oBulk'), 100), kvv('qF')::jsonb ->> 'quote_id')) = 'P0414');
UPDATE network_delivery_quotes SET expires_at = now() - interval '1 second' WHERE id = (kvv('qF')::jsonb ->> 'quote_id')::uuid;
SELECT chk('an unused quote that has just expired is refused with P0414', try(format($q$select oq('P60-QUO-00016', %L::jsonb, %L)$q$, ln(kvv('oS'), 40), kvv('qF')::jsonb ->> 'quote_id')) = 'P0414');
SELECT chk('and none of these created an order (old 3 + the quoted 41)', orders_now() = 4);

-- ============ 5. example E: free delivery ============
SELECT as_biz(:'S', :'SUP');
SELECT network_set_delivery_settings(null, 15000);
SELECT as_biz(:'B', :'BUY');
SELECT put('qE', qd(ln(kvv('oS'), 60))::text);
SELECT put('ordE', oq('P60-QUO-00013', ln(kvv('oS'), 60), kvv('qE')::jsonb ->> 'quote_id', 15000)::text);
SELECT chk('E: the buyer pays only the goods (15,000); the order has no delivery fee', (SELECT delivery_fee = 0 AND total = 15000 FROM network_orders WHERE id = (kvv('ordE')::jsonb ->> 'order_id')::uuid));
SELECT chk('E: the 1,956 the supplier bears is kept on the order record', (SELECT delivery_borne_by_supplier = 1956 AND delivery_charged = 0 FROM network_order_delivery WHERE order_id = (kvv('ordE')::jsonb ->> 'order_id')::uuid));
SELECT put('vE', network_order_delivery_view((kvv('ordE')::jsonb ->> 'order_id')::uuid)::text);
SELECT chk('E: the buyer''s view shows "supplier pays" and not the supplier''s cost, rates, places or private part',
  kvv('vE')::jsonb ->> 'role' = 'BUYER' AND kvv('vE')::jsonb ->> 'delivery_free_reason' = 'SUPPLIER_PAYS' AND kvv('vE') !~ '1956' AND kvv('vE') !~ 'borne' AND kvv('vE') !~ 'private' AND kvv('vE') !~ 'rate_' AND kvv('vE') !~ '36\.8219' AND kvv('vE') !~ 'Main yard');
SELECT as_biz(:'S', :'SUP');
SELECT put('vES', network_order_delivery_view((kvv('ordE')::jsonb ->> 'order_id')::uuid)::text);
SELECT chk('E: the supplier''s view shows what to dispatch and what they bear, but no coordinates, no rates and no policy',
  kvv('vES')::jsonb ->> 'role' = 'SUPPLIER' AND (kvv('vES')::jsonb ->> 'delivery_borne_by_supplier')::numeric = 1956 AND kvv('vES')::jsonb #>> '{vehicle,code}' = 'PICKUP' AND kvv('vES')::jsonb ->> 'dest_county' = 'Kiambu'
  AND kvv('vES') !~ 'dest_lat' AND kvv('vES') !~ '36\.9' AND kvv('vES') !~ '1\.1' AND kvv('vES') !~ 'rate' AND kvv('vES') !~ 'policy' AND kvv('vES') !~ 'private');
SELECT network_set_delivery_settings(null, null);
SELECT as_biz(:'X', :'BUY');
SELECT chk('another business cannot see the delivery details, nor can anyone for an order without a quote', try(format($q$select network_order_delivery_view(%L)$q$, kvv('ordE')::jsonb ->> 'order_id')) = '42501');
SELECT as_biz(:'B', :'BUY');
SELECT chk('no delivery details for an order placed without a quote', try(format($q$select network_order_delivery_view(%L)$q$, kvv('oldOrder'))) = '42501');
SELECT chk('the buyer reads the breakdown of an ordinary quoted order', jsonb_array_length(network_order_delivery_view((kvv('ordA')::jsonb ->> 'order_id')::uuid) #> '{delivery,lines}') = 1
  AND (network_order_delivery_view((kvv('ordA')::jsonb ->> 'order_id')::uuid) ->> 'landed_total')::numeric = 11956);

-- ============ 6. the supplier confirms: the quoted delivery charge stays ============
SELECT as_biz(:'S', :'SUP');
SELECT chk('confirming keeps the quoted delivery in the total (10,000 + 1,956)', (network_confirm_order((kvv('ordA')::jsonb ->> 'order_id')::uuid, 'P60-CONF-0001') ->> 'total')::numeric = 11956);

-- ============ 7. who else can see what ============
SELECT as_biz(:'B', :'BUY');
SELECT chk('the order list still works and shows the order total, not the private part', (SELECT count(*) FROM jsonb_array_elements(network_my_orders('PURCHASES', null)) e WHERE e ? 'total') >= 1
  AND network_my_orders('PURCHASES', null)::text !~ 'private' AND network_my_orders('PURCHASES', null)::text !~ 'borne');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier''s order list does not carry the private quote part either', network_my_orders('SALES', null)::text !~ 'private' AND network_my_orders('SALES', null)::text !~ 'rate_id');
SELECT chk('order detail does not leak the quote', network_get_order((kvv('ordE')::jsonb ->> 'order_id')::uuid)::text !~ 'private' AND network_get_order((kvv('ordE')::jsonb ->> 'order_id')::uuid)::text !~ 'delivery_borne');
