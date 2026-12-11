-- Scenarios for phase62 (receipt, delivered trips, dispute replies and resolution) on a SCRATCH database (run by phase62_run.sh). Results land in t_res.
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
CREATE FUNCTION ord(p_ref text, p_method text, p_qty numeric DEFAULT 10) RETURNS jsonb LANGUAGE sql AS $$
  SELECT network_submit_order(p_ref, jsonb_build_array(jsonb_build_object('offer_id', kvv('oS'), 'quantity', p_qty)), p_method, CASE WHEN p_method = 'DELIVERY' THEN 'Kikuyu town' END, null, null) $$;
CREATE FUNCTION lid(p_order text) RETURNS text LANGUAGE sql AS $$ SELECT id::text FROM network_order_lines WHERE order_id = kvv(p_order)::uuid ORDER BY id LIMIT 1 $$;
CREATE FUNCTION qrec(p_order text) RETURNS numeric LANGUAGE sql AS $$ SELECT sum(qty_received) FROM network_order_lines WHERE order_id = kvv(p_order)::uuid $$;
CREATE FUNCTION ostat(p_order text) RETURNS text LANGUAGE sql AS $$ SELECT status FROM network_orders WHERE id = kvv(p_order)::uuid $$;
CREATE FUNCTION rl(p_order text, p_qty numeric) RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_array(jsonb_build_object('line_id', lid(p_order), 'quantity', p_qty)) $$;
GRANT EXECUTE ON FUNCTION today_n(), ord(text, text, numeric), lid(text), qrec(text), ostat(text), rl(text, numeric) TO PUBLIC;

-- orders: A full receipt; B partial receipts; C part sent (4 of 10); D collection; E not yet sent; F dispute with nothing received; G dispute after a part receipt; H trips
SELECT as_biz(:'B', :'BUY');
SELECT put('oA', ord('P62-ORD-A0001','DELIVERY') ->> 'order_id');
SELECT put('oB', ord('P62-ORD-B0001','DELIVERY') ->> 'order_id');
SELECT put('oC', ord('P62-ORD-C0001','DELIVERY') ->> 'order_id');
SELECT put('oD', ord('P62-ORD-D0001','COLLECTION') ->> 'order_id');
SELECT put('oE', ord('P62-ORD-E0001','DELIVERY') ->> 'order_id');
SELECT put('oF', ord('P62-ORD-F0001','DELIVERY') ->> 'order_id');
SELECT put('oG', ord('P62-ORD-G0001','DELIVERY') ->> 'order_id');
SELECT put('oH', ord('P62-ORD-H0001','DELIVERY') ->> 'order_id');
SELECT put('oH2', ord('P62-ORD-H0002','DELIVERY') ->> 'order_id');
SELECT as_biz(:'S', :'SUP');
SELECT network_confirm_order(kvv(k)::uuid, 'P62-CNF-' || k) FROM unnest(ARRAY['oA','oB','oC','oD','oF','oG','oH','oH2']) k;
SELECT network_dispatch_order(kvv(k)::uuid, 'P62-DSP-' || k) FROM unnest(ARRAY['oA','oB','oD','oF','oG','oH','oH2']) k;
SELECT network_dispatch_order(kvv('oC')::uuid, 'P62-DSP-oC', jsonb_build_array(jsonb_build_object('line_id', lid('oC'), 'quantity', 4)));

-- ============ 1. locks and grants ============
SELECT chk('the new table is locked', (SELECT relrowsecurity FROM pg_class WHERE relname = 'network_dispute_messages')
  AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r, 'network_dispute_messages', p)));
SELECT chk('four API functions: signed-in yes, visitors no; the two helpers are closed', (SELECT bool_and(has_function_privilege('authenticated', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE'))
  FROM unnest(ARRAY['network_receive_order(uuid,text,jsonb,text,uuid)','network_dispute_say(uuid,text,text)','network_dispute_resolve(uuid,text,text)','network_order_dispute(uuid)']) f)
  AND NOT has_function_privilege('authenticated', '_net_receipt_status(uuid)', 'EXECUTE') AND NOT has_function_privilege('authenticated', '_net_dispute_history_guard()', 'EXECUTE'));
SELECT chk('trip statuses now include DELIVERED', EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'network_shipments_status_check' AND pg_get_constraintdef(oid) LIKE '%DELIVERED%'));

-- ============ 2. a full receipt ============
SELECT as_biz(:'B', :'BUY');
SELECT put('rA', network_receive_order(kvv('oA')::uuid, 'P62-RCV-A0001')::text);
SELECT chk('receiving everything marks the order RECEIVED and every line fully received', (kvv('rA')::jsonb ->> 'status') = 'RECEIVED' AND ostat('oA') = 'RECEIVED' AND qrec('oA') = 10);
SELECT chk('the order history gets a RECEIVED event', EXISTS (SELECT 1 FROM network_order_events WHERE order_id = kvv('oA')::uuid AND event = 'RECEIVED'));
SELECT put('rA2', network_receive_order(kvv('oA')::uuid, 'P62-RCV-A0001')::text);
SELECT chk('retrying with the same reference returns the same answer and does not receive twice', (kvv('rA2')::jsonb - 'duplicate') = (kvv('rA')::jsonb - 'duplicate') AND (kvv('rA2')::jsonb ->> 'duplicate') = 'true' AND qrec('oA') = 10);
SELECT chk('receiving again with a new reference is refused (P0413)', try(format($q$select network_receive_order(%L,'P62-RCV-A0002')$q$, kvv('oA'))) = 'P0413');
SELECT chk('the order screen data shows qty_received', (SELECT (l ->> 'qty_received')::numeric = 10 FROM jsonb_array_elements(network_get_order(kvv('oA')::uuid) -> 'lines') l LIMIT 1));

-- ============ 3. partial receipts ============
SELECT put('rB1', network_receive_order(kvv('oB')::uuid, 'P62-RCV-B0001', rl('oB', 6))::text);
SELECT chk('receiving 6 of 10 sent makes the order PARTIALLY_RECEIVED', (kvv('rB1')::jsonb ->> 'status') = 'PARTIALLY_RECEIVED' AND ostat('oB') = 'PARTIALLY_RECEIVED' AND qrec('oB') = 6);
SELECT chk('more than is left (5 of 4) is refused (22023) and changes nothing', try(format($q$select network_receive_order(%L,'P62-RCV-B0002',%L)$q$, kvv('oB'), rl('oB', 5))) = '22023' AND qrec('oB') = 6);
SELECT put('rB3', network_receive_order(kvv('oB')::uuid, 'P62-RCV-B0003', rl('oB', 4), 'rest came in a second lorry')::text);
SELECT chk('receiving the last 4 completes it: RECEIVED', (kvv('rB3')::jsonb ->> 'status') = 'RECEIVED' AND qrec('oB') = 10);

-- ============ 4. part sent: the order does not close ============
SELECT put('rC1', network_receive_order(kvv('oC')::uuid, 'P62-RCV-C0001')::text);
SELECT chk('everything sent so far is received but 6 are still to send: the order stays DISPATCHED, not RECEIVED', (kvv('rC1')::jsonb ->> 'status') = 'DISPATCHED' AND ostat('oC') = 'DISPATCHED' AND qrec('oC') = 4);
SELECT as_biz(:'S', :'SUP');
SELECT network_dispatch_order(kvv('oC')::uuid, 'P62-DSP-oC2');
SELECT as_biz(:'B', :'BUY');
SELECT put('rC2', network_receive_order(kvv('oC')::uuid, 'P62-RCV-C0002')::text);
SELECT chk('after the rest is sent and received the order is RECEIVED', (kvv('rC2')::jsonb ->> 'status') = 'RECEIVED' AND qrec('oC') = 10);

-- ============ 5. collection orders and refusals ============
SELECT chk('a collection order can be received too', (network_receive_order(kvv('oD')::uuid, 'P62-RCV-D0001') ->> 'status') = 'RECEIVED');
SELECT chk('an order not yet sent cannot be received (P0413)', try(format($q$select network_receive_order(%L,'P62-RCV-E0001')$q$, kvv('oE'))) = 'P0413');
SELECT chk('a line from another order, a line twice, nothing, a negative and a non-list are refused (22023)',
  try(format($q$select network_receive_order(%L,'P62-RCV-F0001',%L)$q$, kvv('oF'), jsonb_build_array(jsonb_build_object('line_id', lid('oG'), 'quantity', 1)))) = '22023'
  AND try(format($q$select network_receive_order(%L,'P62-RCV-F0002',%L)$q$, kvv('oF'), jsonb_build_array(jsonb_build_object('line_id', lid('oF'), 'quantity', 1), jsonb_build_object('line_id', lid('oF'), 'quantity', 1)))) = '22023'
  AND try(format($q$select network_receive_order(%L,'P62-RCV-F0003',%L)$q$, kvv('oF'), rl('oF', 0))) = '22023'
  AND try(format($q$select network_receive_order(%L,'P62-RCV-F0004',%L)$q$, kvv('oF'), rl('oF', -1))) = '22023'
  AND try(format($q$select network_receive_order(%L,'P62-RCV-F0005','{"a":1}')$q$, kvv('oF'))) = '22023'
  AND try(format($q$select network_receive_order(%L,'P62-RCV-F0006',null,%L)$q$, kvv('oF'), repeat('n', 301))) = '22023');
SELECT chk('one good line next to a line of another order refuses the whole receipt (22023)', try(format($q$select network_receive_order(%L,'P62-RCV-F0011',%L)$q$, kvv('oF'),
  jsonb_build_array(jsonb_build_object('line_id', lid('oF'), 'quantity', 1), jsonb_build_object('line_id', lid('oG'), 'quantity', 1)))) = '22023');
SELECT chk('none of those received anything', qrec('oF') = 0 AND ostat('oF') = 'DISPATCHED');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier cannot record a receipt (42501)', try(format($q$select network_receive_order(%L,'P62-RCV-F0007')$q$, kvv('oF'))) = '42501');
SELECT as_biz(:'X', :'BUY');
SELECT chk('another business cannot (42501)', try(format($q$select network_receive_order(%L,'P62-RCV-F0008')$q$, kvv('oF'))) = '42501');
SELECT as_biz(:'B', :'NOPERM');
SELECT chk('without the purchasing permission nobody can (42501)', try(format($q$select network_receive_order(%L,'P62-RCV-F0009')$q$, kvv('oF'))) = '42501');

-- ============ 6. a receipt can close a trip ============
SELECT as_biz(:'S', :'SUP');
SELECT put('shH', network_add_shipment(kvv('oH')::uuid, 'P62-SHP-H0001', 'KDA 777H', 'Peter Kamau', '0712 345 678') ->> 'shipment_id');
SELECT put('shH2', network_add_shipment(kvv('oH2')::uuid, 'P62-SHP-H0002', 'KDB 888H') ->> 'shipment_id');
SELECT chk('the supplier cannot set DELIVERED (22023)', try(format($q$select network_update_shipment(%L,'DELIVERED')$q$, kvv('shH'))) = '22023');
SELECT as_biz(:'B', :'BUY');
SELECT chk('the buyer cannot move a trip (42501)', try(format($q$select network_update_shipment(%L,'IN_TRANSIT')$q$, kvv('shH'))) = '42501');
SELECT chk('a trip of another order is refused (22023) and nothing is received', try(format($q$select network_receive_order(%L,'P62-RCV-H0001',null,null,%L)$q$, kvv('oH'), kvv('shH2'))) = '22023' AND qrec('oH') = 0 AND ostat('oH') = 'DISPATCHED');
SELECT chk('a made-up trip id is refused (22023)', try(format($q$select network_receive_order(%L,'P62-RCV-H0002',null,null,%L)$q$, kvv('oH'), '00000000-0000-0000-0000-00000000dead')) = '22023');
SELECT put('rH', network_receive_order(kvv('oH')::uuid, 'P62-RCV-H0003', null, 'all good', kvv('shH')::uuid)::text);
SELECT chk('receiving with a trip marks the trip DELIVERED and the order RECEIVED', (kvv('rH')::jsonb ->> 'status') = 'RECEIVED' AND (SELECT status FROM network_shipments WHERE id = kvv('shH')::uuid) = 'DELIVERED'
  AND EXISTS (SELECT 1 FROM network_shipment_events WHERE shipment_id = kvv('shH')::uuid AND event = 'DELIVERED' AND detail ->> 'note' = 'all good'));
SELECT chk('the buyer reads the trip as DELIVERED', (network_order_shipments(kvv('oH')::uuid) -> 0 ->> 'status') = 'DELIVERED');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier cannot move a delivered trip (P0413)', try(format($q$select network_update_shipment(%L,'OUT_FOR_DELIVERY')$q$, kvv('shH'))) = 'P0413');
SELECT as_biz(:'B', :'BUY');
SELECT put('rH2', network_receive_order(kvv('oH2')::uuid, 'P62-RCV-H0004', rl('oH2', 3), null, kvv('shH2')::uuid)::text);
SELECT chk('a part receipt can name its trip too: the trip is DELIVERED, the order PARTIALLY_RECEIVED', (kvv('rH2')::jsonb ->> 'status') = 'PARTIALLY_RECEIVED' AND (SELECT status FROM network_shipments WHERE id = kvv('shH2')::uuid) = 'DELIVERED');
SELECT chk('the same trip cannot be delivered twice (22023)', try(format($q$select network_receive_order(%L,'P62-RCV-H0005',null,null,%L)$q$, kvv('oH2'), kvv('shH2'))) = '22023' AND qrec('oH2') = 3);

-- ============ 7. a dispute: raise, reply, read, resolve ============
SELECT network_dispute_order(kvv('oF')::uuid, 'Only 6 pallets came');
SELECT chk('a buyer cannot record a receipt while the order is disputed (P0413), and is told why', try(format($q$select network_receive_order(%L,'P62-RCV-F0010')$q$, kvv('oF'))) = 'P0413' AND trym(format($q$select network_receive_order(%L,'P62-RCV-F0012')$q$, kvv('oF'))) LIKE '%open problem%');
SELECT chk('a message on an order that is not disputed is refused (P0413)', try(format($q$select network_dispute_say(%L,'P62-SAY-A0001','hello')$q$, kvv('oA'))) = 'P0413');
SELECT chk('the buyer can add a message', (network_dispute_say(kvv('oF')::uuid, 'P62-SAY-F0001', 'Photo of the load sent by WhatsApp') ->> 'ok') = 'true');
SELECT chk('an empty message and a 501-character message are refused (22023)', try(format($q$select network_dispute_say(%L,'P62-SAY-F0002','   ')$q$, kvv('oF'))) = '22023'
  AND try(format($q$select network_dispute_say(%L,'P62-SAY-F0003',%L)$q$, kvv('oF'), repeat('m', 501))) = '22023');
SELECT as_biz(:'S', :'SUP');
SELECT chk('the supplier can reply', (network_dispute_say(kvv('oF')::uuid, 'P62-SAY-F0004', 'We will send the missing 4 tomorrow') ->> 'ok') = 'true');
SELECT chk('a retry with the same reference adds no second message', (network_dispute_say(kvv('oF')::uuid, 'P62-SAY-F0004', 'We will send the missing 4 tomorrow') ->> 'ok') = 'true'
  AND (SELECT count(*) FROM network_dispute_messages WHERE order_id = kvv('oF')::uuid) = 2);
SELECT put('dF', network_order_dispute(kvv('oF')::uuid)::text);
SELECT chk('the supplier reads the reason, the state and both messages in order, with who wrote each', (kvv('dF')::jsonb ->> 'state') = 'OPEN' AND (kvv('dF')::jsonb ->> 'reason') = 'Only 6 pallets came'
  AND (kvv('dF')::jsonb ->> 'raised_by_me') = 'false' AND jsonb_array_length(kvv('dF')::jsonb -> 'messages') = 2
  AND (kvv('dF')::jsonb -> 'messages' -> 0 ->> 'side') = 'BUYER' AND (kvv('dF')::jsonb -> 'messages' -> 1 ->> 'by_me') = 'true');
SELECT chk('what the supplier reads has no private data', kvv('dF') NOT LIKE '%SECRET%' AND kvv('dF') NOT LIKE '%supplier_product_id%' AND kvv('dF') NOT LIKE '%actor%');
SELECT chk('the supplier cannot close the problem (42501)', try(format($q$select network_dispute_resolve(%L,'P62-RES-F0001','done')$q$, kvv('oF'))) = '42501');
SELECT as_biz(:'S', 'sales.create,sales.view,purchases.create');
SELECT chk('even a supplier user who also holds the purchasing permission cannot close it, nor record a receipt (42501)', try(format($q$select network_dispute_resolve(%L,'P62-RES-F0001B','done')$q$, kvv('oF'))) = '42501' AND try(format($q$select network_receive_order(%L,'P62-RCV-F0013')$q$, kvv('oF'))) = '42501');
SELECT as_biz(:'X', :'SUP');
SELECT chk('another business can neither read nor write (42501)', try(format($q$select network_order_dispute(%L)$q$, kvv('oF'))) = '42501' AND try(format($q$select network_dispute_say(%L,'P62-SAY-F0005','hi')$q$, kvv('oF'))) = '42501');
SELECT as_biz(:'B', :'BUY');
SELECT chk('closing needs a note (22023)', try(format($q$select network_dispute_resolve(%L,'P62-RES-F0002','')$q$, kvv('oF'))) = '22023');
SELECT put('resF', network_dispute_resolve(kvv('oF')::uuid, 'P62-RES-F0003', 'Supplier agreed to resend')::text);
SELECT chk('closing a dispute where nothing was received puts the order back to DISPATCHED', (kvv('resF')::jsonb ->> 'status') = 'DISPATCHED' AND ostat('oF') = 'DISPATCHED');
SELECT put('resF2', network_dispute_resolve(kvv('oF')::uuid, 'P62-RES-F0003', 'Supplier agreed to resend')::text);
SELECT chk('retrying the close returns the same answer', (kvv('resF2')::jsonb - 'duplicate') = (kvv('resF')::jsonb - 'duplicate') AND (kvv('resF2')::jsonb ->> 'duplicate') = 'true');
SELECT chk('closing again with a new reference is refused (P0413)', try(format($q$select network_dispute_resolve(%L,'P62-RES-F0004','again')$q$, kvv('oF'))) = 'P0413');
SELECT chk('a message after it is closed is refused (P0413)', try(format($q$select network_dispute_say(%L,'P62-SAY-F0006','late')$q$, kvv('oF'))) = 'P0413');
SELECT put('dF2', network_order_dispute(kvv('oF')::uuid)::text);
SELECT chk('the closed dispute reads RESOLVED with the closing note last', (kvv('dF2')::jsonb ->> 'state') = 'RESOLVED' AND (kvv('dF2')::jsonb -> 'messages' -> 2 ->> 'kind') = 'RESOLUTION'
  AND (kvv('dF2')::jsonb -> 'messages' -> 2 ->> 'message') = 'Supplier agreed to resend');
SELECT chk('after it is closed the buyer can receive again', (network_receive_order(kvv('oF')::uuid, 'P62-RCV-F0011') ->> 'status') = 'RECEIVED');
SELECT chk('an order never disputed reads state NONE', (network_order_dispute(kvv('oA')::uuid) ->> 'state') = 'NONE');

-- ============ 8. a dispute after a part receipt; a second dispute starts a fresh thread; the message limit ============
SELECT network_receive_order(kvv('oG')::uuid, 'P62-RCV-G0001', rl('oG', 7));
SELECT network_dispute_order(kvv('oG')::uuid, 'The rest is damaged');
SELECT network_dispute_say(kvv('oG')::uuid, 'P62-SAY-G' || lpad(g::text, 4, '0'), 'message ' || g) FROM generate_series(1, 30) g;
SELECT chk('thirty messages are accepted, the thirty-first is refused (22023)', (SELECT count(*) FROM network_dispute_messages WHERE order_id = kvv('oG')::uuid) = 30
  AND try(format($q$select network_dispute_say(%L,'P62-SAY-G0031','one more')$q$, kvv('oG'))) = '22023');
SELECT put('resG', network_dispute_resolve(kvv('oG')::uuid, 'P62-RES-G0001', 'Credit note promised')::text);
SELECT chk('closing a dispute after a part receipt returns the order to PARTIALLY_RECEIVED', (kvv('resG')::jsonb ->> 'status') = 'PARTIALLY_RECEIVED' AND ostat('oG') = 'PARTIALLY_RECEIVED');
SELECT network_dispute_order(kvv('oG')::uuid, 'Second problem');
SELECT put('dG', network_order_dispute(kvv('oG')::uuid)::text);
SELECT chk('a second dispute shows only its own thread, with room for new messages', (kvv('dG')::jsonb ->> 'reason') = 'Second problem' AND (kvv('dG')::jsonb ->> 'state') = 'OPEN'
  AND jsonb_array_length(kvv('dG')::jsonb -> 'messages') = 0 AND (network_dispute_say(kvv('oG')::uuid, 'P62-SAY-G0032', 'fresh start') ->> 'ok') = 'true');

-- ============ 9. history cannot be changed ============
SELECT chk('a dispute message cannot be edited or deleted, even by the owner role (42501)', try('update network_dispute_messages set message = ''x''') = '42501' AND try('delete from network_dispute_messages') = '42501');
SELECT chk('the dispute and receipt events never carry free text into the order timeline for other events', NOT EXISTS (SELECT 1 FROM network_order_events WHERE event IN ('DISPUTE_MESSAGE','DISPUTE_RESOLVED') AND detail ? 'message'));
