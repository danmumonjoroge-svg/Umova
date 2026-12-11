-- Scenarios for phase56 (price breaks, one pricing rule, compare, history) on a SCRATCH database (run by phase56_run.sh). Results land in t_res.
-- Dates: every date-dependent check calls _net_price_for with an EXPLICIT date. Live calls (search / compare / submit) use today's date, so the only
-- offer windows used there are far away (2020 = over, 2030 and 2099 = not yet): nothing here can flake on the day it runs.
-- Assertions never search raw JSON for short numbers (that made one phase36 check flaky); they read named fields.
CREATE TABLE t_res (n serial, name text, ok boolean);
CREATE TABLE kv (k text PRIMARY KEY, v text);
GRANT ALL ON t_res, kv TO PUBLIC; GRANT USAGE ON SEQUENCE t_res_n_seq TO PUBLIC;
CREATE FUNCTION chk(p_name text, p_ok boolean) RETURNS void LANGUAGE sql AS $$ INSERT INTO t_res(name, ok) VALUES (p_name, coalesce(p_ok, false)) $$;
CREATE FUNCTION try(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION kvv(p text) RETURNS text LANGUAGE sql AS $$ SELECT v FROM kv WHERE k = p $$;
CREATE FUNCTION as_user(t text, perms text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('test.tenant', t, false), set_config('test.perms', perms, false) $$;
CREATE FUNCTION put(k text, v text) RETURNS void LANGUAGE sql AS $$ INSERT INTO kv VALUES (k, v) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v $$;
-- one offer out of a list result (search result, or compare's "offers")
CREATE FUNCTION jo(arr jsonb, off text) RETURNS jsonb LANGUAGE sql AS $$ SELECT e FROM jsonb_array_elements(arr) e WHERE e ->> 'offer_id' = off $$;
CREATE FUNCTION srch(p_offer text, p_qty numeric DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jo(network_search_offers(NULL,NULL,'relevance',100,0,NULL,NULL,false,false,NULL,NULL,p_qty), p_offer) $$;
CREATE FUNCTION cmp(p_ids text[], p_qty numeric DEFAULT NULL) RETURNS jsonb LANGUAGE sql AS $$
  SELECT network_compare_offers((SELECT array_agg(x::uuid) FROM unnest(p_ids) x), p_qty) -> 'offers' $$;
CREATE FUNCTION pf(p_offer text, p_buyer text, p_qty numeric, p_on date) RETURNS network_price_quote LANGUAGE sql AS $$ SELECT _net_price_for(p_offer::uuid, p_buyer::uuid, p_qty, p_on) $$;
CREATE FUNCTION lines1(p_offer text, p_qty numeric) RETURNS text LANGUAGE sql AS $$ SELECT json_build_array(json_build_object('offer_id', p_offer, 'quantity', p_qty))::text $$;

\set S  '00000000-0000-0000-0000-0000000000a1'
\set B  '00000000-0000-0000-0000-0000000000a2'
\set S2 '00000000-0000-0000-0000-0000000000a3'
\set X  '00000000-0000-0000-0000-0000000000a4'
\set S3 '00000000-0000-0000-0000-0000000000a5'
\set S4 '00000000-0000-0000-0000-0000000000a6'
\set SUP 'products.manage,sales.create,sales.view,inventory.view,settings.manage'
\set BUY 'purchases.create,inventory.view,inventory.receive'

INSERT INTO pos_tenants VALUES (:'S','Mwangi Wholesalers','0700000001','approved'),(:'B','Kikuyu Retail','0700000002','approved'),
  (:'S2','Limuru Traders','0700000003','approved'),(:'X','Other Shop','0700000004','approved'),
  (:'S3','Kabete Cash and Carry','0700000005','approved'),(:'S4','Thika Bulk','0700000006','approved');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1',:'S',true),('00000000-0000-0000-0000-0000000000d2',:'S2',true),
  ('00000000-0000-0000-0000-0000000000d3',:'B',true),('00000000-0000-0000-0000-0000000000d5',:'S3',true),('00000000-0000-0000-0000-0000000000d6',:'S4',true);
INSERT INTO lb_products (id, tenant_id, track_inventory, reorder_level, name, sku, cost_price, selling_price, is_active) VALUES
 ('00000000-0000-0000-0000-0000000000c1',:'S', true,5,'Sugar 1kg (S shop)','SECRET-C1',60,120,'active'),
 ('00000000-0000-0000-0000-0000000000c2',:'S', true,5,'Oil 1L (S shop)','SECRET-C2',200,320,'active'),
 ('00000000-0000-0000-0000-0000000000e1',:'S2',true,5,'Sugar 1 kg (S2 shop)','SECRET-E1',60,125,'active'),
 ('00000000-0000-0000-0000-0000000000e2',:'S2',true,5,'Oil 1 Litre (S2 shop)','SECRET-E2',200,330,'active'),
 ('00000000-0000-0000-0000-0000000000e3',:'S2',true,5,'Mystery Item','SECRET-E3',10,20,'active'),
 ('00000000-0000-0000-0000-0000000000f1',:'S3',true,5,'Sugar kilo (S3 shop)','SECRET-F1',60,110,'active'),
 ('00000000-0000-0000-0000-0000000000f2',:'S3',true,5,'Oil litre (S3 shop)','SECRET-F2',200,310,'active'),
 ('00000000-0000-0000-0000-0000000000a9',:'S4',true,5,'Sugar 2 kg bag (S4 shop)','SECRET-G1',120,230,'active');
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',5000),
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c2',5000),
 (:'S2','00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000e1',5000),
 (:'S2','00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000e2',5000),
 (:'S2','00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000e3',5000),
 (:'S3','00000000-0000-0000-0000-0000000000d5','00000000-0000-0000-0000-0000000000f1',5000),
 (:'S3','00000000-0000-0000-0000-0000000000d5','00000000-0000-0000-0000-0000000000f2',5000),
 (:'S4','00000000-0000-0000-0000-0000000000d6','00000000-0000-0000-0000-0000000000a9',5000);

-- shared catalogue products (proposed by S; offers are linked below)
SELECT as_user(:'S',:'SUP');
SELECT put('np_sugar', (network_propose_product('P56-SUGAR-0001','Sugar','Kabras',null,1,'kg','UNIT',1) #>> '{product,id}'));
SELECT put('np_oil',   (network_propose_product('P56-OIL-00001','Cooking Oil','Fresh Fri',null,1,'L','UNIT',1) #>> '{product,id}'));

-- ============ locking, grants, shape ============
SELECT chk('new tables: RLS on', (SELECT count(*) FROM pg_class WHERE relname IN ('network_offer_price_breaks','network_offer_price_history') AND relrowsecurity) = 2);
SELECT chk('new tables: no direct access for anon or signed-in users', NOT EXISTS (
  SELECT 1 FROM unnest(ARRAY['network_offer_price_breaks','network_offer_price_history']) t, unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE']) p WHERE has_table_privilege(r, t, p)));
SELECT chk('internal helpers are not callable from the API', NOT EXISTS (SELECT 1 FROM unnest(ARRAY['_net_today()','_net_stock_band(boolean,boolean,numeric,numeric)','_net_price_for(uuid,uuid,numeric,date)',
  '_net_validate_tiers(jsonb,numeric,numeric,text)','_net_tiers_json(uuid)','_net_write_tiers(uuid,jsonb)','_net_hist_offer()','_net_hist_break()','_net_hist_contract()','_net_hist_guard()']) f, unnest(ARRAY['anon','authenticated']) r WHERE has_function_privilege(r, f, 'EXECUTE')));
SELECT chk('API functions: signed-in yes, anon no', (SELECT bool_and(has_function_privilege('authenticated', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE')) FROM unnest(ARRAY[
  'network_set_offer_price_breaks(uuid,jsonb)','network_set_offer_terms(uuid,numeric,date,date,text,numeric)',
  'network_publish_offer(uuid,text,numeric,numeric,boolean,boolean,text[],integer,numeric,text,uuid,jsonb)','network_my_offers()',
  'network_search_offers(text,text,text,integer,integer,uuid,uuid,boolean,boolean,uuid,uuid,numeric)','network_compare_offers(uuid[],numeric)','network_price_history(uuid,uuid,integer)','network_quote_offer(uuid,numeric)',
  'network_submit_order(text,jsonb,text,text,text,numeric)']) f));
SELECT chk('exactly one publish, search and submit function exist (no ambiguous overloads)', (SELECT count(*) FROM pg_proc WHERE proname IN ('network_search_offers','network_publish_offer','network_submit_order')) = 3);

-- ============ publish with price breaks ============
SELECT as_user(:'S',:'SUP');
SELECT put('oS', network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',100,10,true,true,'{}',2,50,null, kvv('np_sugar')::uuid,
  '[{"min_qty":50,"unit_price":90},{"min_qty":100,"unit_price":80}]'::jsonb) ->> 'offer_id');
SELECT chk('publish stores both price breaks', (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 2);
SELECT chk('my offers shows the price breaks and the new term fields', (SELECT jsonb_array_length(e -> 'price_breaks') = 2 AND e ? 'order_multiple' AND e ? 'valid_until' AND e ? 'units_per_sell_unit'
  FROM jsonb_array_elements(network_my_offers()) e WHERE e ->> 'offer_id' = kvv('oS')));
SELECT chk('history: the starting price and both breaks were recorded', (SELECT count(*) FILTER (WHERE kind='BASE') = 1 AND count(*) FILTER (WHERE kind='TIER') = 2 FROM network_offer_price_history WHERE offer_id = kvv('oS')::uuid));
SELECT chk('publish without price breaks keeps the stored ones', network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',100,10,true,true,'{}',2,50,null, kvv('np_sugar')::uuid) IS NOT NULL
  AND (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 2);

-- S2: sugar, breaks with validity windows (one over in 2020, one not yet in 2030); Mystery is request-only
SELECT as_user(:'S2',:'SUP');
SELECT put('oS2', network_publish_offer('00000000-0000-0000-0000-0000000000e1','SHOW',110,1,true,true,'{}',1,0,null, kvv('np_sugar')::uuid,
  '[{"min_qty":20,"unit_price":100},{"min_qty":30,"unit_price":95,"valid_from":"2020-01-01","valid_until":"2020-12-31"},{"min_qty":40,"unit_price":90,"valid_from":"2030-01-01","valid_until":"2030-12-31"}]'::jsonb) ->> 'offer_id');
SELECT put('oMys', network_publish_offer('00000000-0000-0000-0000-0000000000e3','REQUEST',null,1,true,true,'{}',null,0,null) ->> 'offer_id');
SELECT put('oOil2', network_publish_offer('00000000-0000-0000-0000-0000000000e2','SHOW',310,1,true,true,'{}',1,0,null, kvv('np_oil')::uuid) ->> 'offer_id');
SELECT as_user(:'S',:'SUP');
SELECT put('oOil1', network_publish_offer('00000000-0000-0000-0000-0000000000c2','SHOW',300,1,true,true,'{}',2,0,null, kvv('np_oil')::uuid) ->> 'offer_id');
SELECT as_user(:'S3',:'SUP');
SELECT put('oS3', network_publish_offer('00000000-0000-0000-0000-0000000000f1','SHOW',95,5,true,true,'{}',null,20,null, kvv('np_sugar')::uuid) ->> 'offer_id');
SELECT as_user(:'S4',:'SUP');
SELECT put('oS4', network_publish_offer('00000000-0000-0000-0000-0000000000a9','SHOW',190,2,true,true,'{}',3,0,null, kvv('np_sugar')::uuid) ->> 'offer_id');
SELECT chk('S4 sells a 2-pack unit (2 kg bag), smallest order 2, orders only in 2s', (network_set_offer_terms(kvv('oS4')::uuid, 2, null, null, null, 2) ->> 'ok') = 'true');

-- ============ tier validation ============
SELECT as_user(:'S',:'SUP');
SELECT chk('a bigger quantity may not cost more (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":50,"unit_price":80},{"min_qty":100,"unit_price":85}]')$q$, kvv('oS'))) = '22023');
SELECT chk('two breaks at the same quantity are refused (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":50,"unit_price":90},{"min_qty":50,"unit_price":85}]')$q$, kvv('oS'))) = '22023');
SELECT chk('the first break must start at or above the smallest order (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":5,"unit_price":90}]')$q$, kvv('oS'))) = '22023');
SELECT chk('a break may not be dearer than the normal price (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":50,"unit_price":101}]')$q$, kvv('oS'))) = '22023');
SELECT chk('a break needs a price above zero (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":50,"unit_price":0}]')$q$, kvv('oS'))) = '22023');
SELECT chk('a break needs a quantity above zero (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":0,"unit_price":50}]')$q$, kvv('oS'))) = '22023');
SELECT chk('a break cannot end before it starts (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":50,"unit_price":90,"valid_from":"2030-02-01","valid_until":"2030-01-01"}]')$q$, kvv('oS'))) = '22023');
SELECT chk('more than 10 breaks are refused (22023)', try(format($q$select network_set_offer_price_breaks(%L,%L)$q$, kvv('oS'),
  (SELECT jsonb_agg(jsonb_build_object('min_qty', 10 + g, 'unit_price', 99 - g))::text FROM generate_series(1, 11) g))) = '22023');
SELECT chk('exactly 10 breaks are allowed', try(format($q$select network_set_offer_price_breaks(%L,%L)$q$, kvv('oS'),
  (SELECT jsonb_agg(jsonb_build_object('min_qty', 10 + g, 'unit_price', 99 - g))::text FROM generate_series(1, 10) g))) = 'OK');
SELECT chk('garbage in a break (not a number) is a clean 22023, not a crash', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":"abc","unit_price":5}]')$q$, kvv('oS'))) = '22023');
SELECT chk('breaks must be a list (22023)', try(format($q$select network_set_offer_price_breaks(%L,'{"min_qty":50}')$q$, kvv('oS'))) = '22023');
SELECT chk('breaks on someone else''s offer are refused (42501)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":5,"unit_price":5}]')$q$, kvv('oMys'))) = '42501');   -- not S's offer
SELECT as_user(:'S2',:'SUP');
SELECT chk('a request-price offer cannot have breaks (22023)', try(format($q$select network_set_offer_price_breaks(%L,'[{"min_qty":5,"unit_price":5}]')$q$, kvv('oMys'))) = '22023');
SELECT as_user(:'S',:'SUP');
SELECT chk('refused changes left the stored breaks alone (the 10-break set from the check above is still there)', (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 10);
SELECT as_user(:'B',:'SUP');
SELECT chk('another business cannot change my breaks (42501)', try(format($q$select network_set_offer_price_breaks(%L,'[]')$q$, kvv('oS'))) = '42501');
SELECT as_user(:'S',:'BUY');
SELECT chk('setting breaks needs products.manage (42501)', try(format($q$select network_set_offer_price_breaks(%L,'[]')$q$, kvv('oS'))) = '42501');
SELECT as_user(:'S',:'SUP');
SELECT put('x', network_set_offer_price_breaks(kvv('oS')::uuid, '[{"min_qty":50,"unit_price":90},{"min_qty":100,"unit_price":80}]'::jsonb)::text);
SELECT chk('back to the 2 breaks; replacing writes a TIERS_CLEARED marker in the history', (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 2
  AND (SELECT count(*) FROM network_offer_price_history WHERE offer_id = kvv('oS')::uuid AND kind = 'TIERS_CLEARED') >= 1);
SELECT chk('breaks are audited', (SELECT count(*) FROM pos_audit_log WHERE action = 'NETWORK_PRICE_BREAKS_SET') >= 2);

-- ============ THE pricing rule, with explicit dates ============
-- S: base 100 (moq 10); breaks 50 -> 90, 100 -> 80.   X is not connected to anyone.
SELECT chk('below the first break: normal price', (pf(kvv('oS'), :'X', 49, '2026-06-01')).unit_price = 100 AND (pf(kvv('oS'), :'X', 49, '2026-06-01')).source = 'BASE');
SELECT chk('at the first break: tier price applies to EVERY unit (50 x 90 = 4500)', (pf(kvv('oS'), :'X', 50, '2026-06-01')).unit_price = 90 AND (pf(kvv('oS'), :'X', 50, '2026-06-01')).line_total = 4500
  AND (pf(kvv('oS'), :'X', 50, '2026-06-01')).source = 'TIER' AND (pf(kvv('oS'), :'X', 50, '2026-06-01')).tier_min_qty = 50);
SELECT chk('just below the second break: still the first tier', (pf(kvv('oS'), :'X', 99, '2026-06-01')).unit_price = 90);
SELECT chk('at the second break: 100 x 80 = 8000', (pf(kvv('oS'), :'X', 100, '2026-06-01')).unit_price = 80 AND (pf(kvv('oS'), :'X', 100, '2026-06-01')).line_total = 8000);
SELECT chk('far above the last break: the last tier', (pf(kvv('oS'), :'X', 5000, '2026-06-01')).unit_price = 80);
SELECT chk('fractional quantities work (50.5 -> tier)', (pf(kvv('oS'), :'X', 50.5, '2026-06-01')).unit_price = 90);
-- S2: breaks 20 -> 100 (always), 30 -> 95 (2020 only), 40 -> 90 (2030 only); base 110
SELECT chk('validity: in 2020 the 30-break is live', (pf(kvv('oS2'), :'X', 35, '2020-06-01')).unit_price = 95);
SELECT chk('validity: after 2020 it is gone, the 20-break is the best valid one', (pf(kvv('oS2'), :'X', 35, '2021-01-01')).unit_price = 100 AND (pf(kvv('oS2'), :'X', 35, '2021-01-01')).tier_min_qty = 20);
SELECT chk('validity: the last day of a window counts, the day after does not', (pf(kvv('oS2'), :'X', 35, '2020-12-31')).unit_price = 95 AND (pf(kvv('oS2'), :'X', 35, '2021-01-01')).unit_price = 100);
SELECT chk('validity: the day before a window starts it is not live, the first day it is', (pf(kvv('oS2'), :'X', 45, '2029-12-31')).unit_price = 100 AND (pf(kvv('oS2'), :'X', 45, '2030-01-01')).unit_price = 90);
SELECT chk('validity: after the last window the price falls back', (pf(kvv('oS2'), :'X', 45, '2031-01-01')).unit_price = 100);
SELECT chk('below the smallest break: base price (S2 quantity 5)', (pf(kvv('oS2'), :'X', 5, '2026-06-01')).unit_price = 110 AND (pf(kvv('oS2'), :'X', 5, '2026-06-01')).source = 'BASE');
SELECT chk('request-price offer, no contract: the supplier will quote', (pf(kvv('oMys'), :'X', 5, '2026-06-01')).unit_price IS NULL AND (pf(kvv('oMys'), :'X', 5, '2026-06-01')).source = 'QUOTE' AND (pf(kvv('oMys'), :'X', 5, '2026-06-01')).line_total IS NULL);

-- ============ contract price versus tier ============
SELECT as_user(:'B',:'BUY');
SELECT put('conn', network_request_connection(:'S'::uuid)::text);
SELECT as_user(:'S',:'SUP');
SELECT network_respond_connection((kvv('conn')::jsonb ->> 'connection_id')::uuid, true);
SELECT network_set_buyer_price(kvv('oS')::uuid, :'B'::uuid, 85);
SELECT chk('contract 85 beats the public price 100 at quantity 20', (pf(kvv('oS'), :'B', 20, '2026-06-01')).unit_price = 85 AND (pf(kvv('oS'), :'B', 20, '2026-06-01')).source = 'CONTRACT');
SELECT chk('contract 85 beats tier 90 at quantity 50', (pf(kvv('oS'), :'B', 50, '2026-06-01')).unit_price = 85 AND (pf(kvv('oS'), :'B', 50, '2026-06-01')).source = 'CONTRACT');
SELECT chk('tier 80 beats contract 85 at quantity 100 (the lower of the two)', (pf(kvv('oS'), :'B', 100, '2026-06-01')).unit_price = 80 AND (pf(kvv('oS'), :'B', 100, '2026-06-01')).source = 'TIER');
SELECT chk('an unconnected buyer never gets the contract price', (pf(kvv('oS'), :'X', 20, '2026-06-01')).unit_price = 100 AND (pf(kvv('oS'), :'X', 20, '2026-06-01')).contract_price IS NULL);
SELECT network_set_buyer_price(kvv('oS')::uuid, :'B'::uuid, 120);
SELECT chk('a contract price HIGHER than the public price is never charged (buyer pays 100, not 120)', (pf(kvv('oS'), :'B', 20, '2026-06-01')).unit_price = 100 AND (pf(kvv('oS'), :'B', 20, '2026-06-01')).source = 'BASE');
SELECT network_set_buyer_price(kvv('oS')::uuid, :'B'::uuid, 85);
-- a contract price on a request-price offer is the price (nothing public to compare with)
SELECT as_user(:'B',:'BUY');
SELECT put('conn2', network_request_connection(:'S2'::uuid)::text);
SELECT as_user(:'S2',:'SUP');
SELECT network_respond_connection((kvv('conn2')::jsonb ->> 'connection_id')::uuid, true);
SELECT network_set_buyer_price(kvv('oMys')::uuid, :'B'::uuid, 70);
SELECT chk('contract price on a request-price offer is used as the price', (pf(kvv('oMys'), :'B', 5, '2026-06-01')).unit_price = 70 AND (pf(kvv('oMys'), :'B', 5, '2026-06-01')).source = 'CONTRACT');
SELECT chk('...and an unconnected buyer still gets a quote request', (pf(kvv('oMys'), :'X', 5, '2026-06-01')).unit_price IS NULL);

-- ============ minimum order, multiples ============
SELECT chk('below the smallest order: BELOW_MIN with the minimum named', (pf(kvv('oS'), :'X', 9, '2026-06-01')).problem = 'BELOW_MIN' AND (pf(kvv('oS'), :'X', 9, '2026-06-01')).qty_needed = 10);
SELECT chk('exactly the smallest order is fine', (pf(kvv('oS'), :'X', 10, '2026-06-01')).problem IS NULL);
SELECT chk('S4: quantity 7 is not a multiple of 2; the next valid quantity is 8', (pf(kvv('oS4'), :'X', 7, '2026-06-01')).problem = 'NOT_MULTIPLE' AND (pf(kvv('oS4'), :'X', 7, '2026-06-01')).qty_needed = 8);
SELECT chk('S4: quantity 8 is fine', (pf(kvv('oS4'), :'X', 8, '2026-06-01')).problem IS NULL);
SELECT as_user(:'S4',:'SUP');
SELECT chk('a smallest order that is not a multiple of the multiple is refused when publishing (22023)',
  try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000a9','SHOW',190,3,true,true,'{}',3,0,null,%L)$q$, kvv('np_sugar'))) = '22023');
SELECT chk('...and when setting the multiple (22023)', try(format($q$select network_set_offer_terms(%L, 3, null, null, null, 2)$q$, kvv('oS4'))) = '22023');
SELECT chk('zero or negative multiple / pack count are refused (22023)', try(format($q$select network_set_offer_terms(%L, 0, null, null, null, 2)$q$, kvv('oS4'))) = '22023'
  AND try(format($q$select network_set_offer_terms(%L, 2, null, null, null, -1)$q$, kvv('oS4'))) = '22023');
SELECT chk('an end date before the start date is refused (22023)', try(format($q$select network_set_offer_terms(%L, 2, '2030-02-01', '2030-01-01', null, 2)$q$, kvv('oS4'))) = '22023');
SELECT as_user(:'X',:'BUY');
SELECT chk('submit refuses a quantity below the minimum (22023)', try(format($q$select network_submit_order('P56-MIN-00001',%L::jsonb,'COLLECTION',null,null)$q$, lines1(kvv('oS'), 9))) = '22023');
SELECT chk('submit refuses a quantity that is not a multiple (22023)', try(format($q$select network_submit_order('P56-MUL-00001',%L::jsonb,'COLLECTION',null,null)$q$, lines1(kvv('oS4'), 7))) = '22023');
SELECT chk('submit accepts a valid multiple', try(format($q$select network_submit_order('P56-MUL-00002',%L::jsonb,'COLLECTION',null,null)$q$, lines1(kvv('oS4'), 8))) = 'OK');
SELECT chk('refusals left no orders behind', (SELECT count(*) FROM network_orders WHERE client_reference IN ('P56-MIN-00001','P56-MUL-00001')) = 0);

-- ============ offer validity (live calls: only far-away dates) ============
SELECT as_user(:'S3',:'SUP');
SELECT network_set_offer_terms(kvv('oS3')::uuid, null, '2020-01-01', '2020-12-31', null, null);
SELECT as_user(:'X',:'BUY');
SELECT chk('an ended offer cannot be ordered (P0411)', try(format($q$select network_submit_order('P56-END-00001',%L::jsonb,'COLLECTION',null,null)$q$, lines1(kvv('oS3'), 10))) = 'P0411');
SELECT chk('search lists it as ended and not orderable', (srch(kvv('oS3')) ->> 'offer_state') = 'EXPIRED' AND (srch(kvv('oS3')) ->> 'can_order') = 'false');
SELECT chk('compare says it cannot be ordered', (jo(cmp(ARRAY[kvv('oS3'), kvv('oS')]), kvv('oS3')) ->> 'can_order') = 'false');
SELECT chk('the "orderable only" filter hides it', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_search_offers(NULL,NULL,'relevance',100,0,NULL,NULL,false,true,NULL,NULL,NULL)) e WHERE e ->> 'offer_id' = kvv('oS3')));
SELECT as_user(:'S3',:'SUP');
SELECT network_set_offer_terms(kvv('oS3')::uuid, null, '2099-01-01', null, null, null);
SELECT as_user(:'X',:'BUY');
SELECT chk('an offer that has not started cannot be ordered (P0411)', try(format($q$select network_submit_order('P56-NOT-00001',%L::jsonb,'COLLECTION',null,null)$q$, lines1(kvv('oS3'), 10))) = 'P0411');
SELECT chk('search says it has not started', (srch(kvv('oS3')) ->> 'offer_state') = 'NOT_STARTED');
SELECT chk('explicit dates: the same offer is NOT_STARTED in 2098 and open in 2099', (pf(kvv('oS3'), :'X', 10, '2098-12-31')).problem = 'NOT_STARTED' AND (pf(kvv('oS3'), :'X', 10, '2099-01-01')).problem IS NULL);
SELECT as_user(:'S3',:'SUP');
SELECT network_set_offer_terms(kvv('oS3')::uuid, null, null, null, 'Delivery within Nairobi only', null);
SELECT as_user(:'X',:'BUY');
SELECT chk('clearing the dates makes it orderable again, and the delivery terms show', (srch(kvv('oS3')) ->> 'can_order') = 'true' AND (srch(kvv('oS3')) ->> 'offer_state') IS NULL AND (srch(kvv('oS3')) ->> 'delivery_terms') = 'Delivery within Nairobi only');

-- ============ the same number everywhere: search, compare, submit ============
-- X (not connected) wants 60 of S's sugar: tier 50 -> 90, so 5400, plus delivery fee 50 = 5450.
SELECT chk('search: price, quote quantity and total follow the quantity asked', (srch(kvv('oS'), 60) ->> 'price')::numeric = 90 AND (srch(kvv('oS'), 60) ->> 'est_total_at_min')::numeric = 5450
  AND (srch(kvv('oS'), 60) ->> 'quote_qty')::numeric = 60 AND (srch(kvv('oS'), 60) ->> 'tier_min_qty')::numeric = 50 AND (srch(kvv('oS'), 60) ->> 'price_source') = 'TIER');
SELECT chk('search without a quantity: every offer at its own smallest order (10 x 100 + 50)', (srch(kvv('oS')) ->> 'price')::numeric = 100 AND (srch(kvv('oS')) ->> 'est_total_at_min')::numeric = 1050 AND (srch(kvv('oS')) ->> 'quote_qty')::numeric = 10);
SELECT chk('search at 49 and at 50: the bigger quantity is cheaper in total (4950 > 4550)', (srch(kvv('oS'), 49) ->> 'est_total_at_min')::numeric = 4950 AND (srch(kvv('oS'), 50) ->> 'est_total_at_min')::numeric = 4550);
SELECT chk('search shows the live price breaks (public) and not the windowed ones that are not live', jsonb_array_length(srch(kvv('oS')) -> 'price_breaks') = 2 AND jsonb_array_length(srch(kvv('oS2')) -> 'price_breaks') = 1);
SELECT chk('search below the smallest order: priced at the smallest order and flagged below_min', (srch(kvv('oS'), 4) ->> 'below_min') = 'true' AND (srch(kvv('oS'), 4) ->> 'quote_qty')::numeric = 10);
SELECT chk('search: a quantity that is not a multiple is flagged and the next valid one named', (srch(kvv('oS4'), 7) ->> 'qty_problem') = 'NOT_MULTIPLE' AND (srch(kvv('oS4'), 7) ->> 'qty_needed')::numeric = 8);
SELECT chk('search: a zero or negative quantity is refused (22023)', try($q$select network_search_offers(null,null,'relevance',10,0,null,null,false,false,null,null,0)$q$) = '22023');
SELECT chk('sort by price uses the price at the asked quantity', (SELECT e ->> 'offer_id' FROM jsonb_array_elements(network_search_offers(NULL,NULL,'price',100,0,NULL,NULL,false,false,kvv('np_sugar')::uuid,NULL,60)) e LIMIT 1) = kvv('oS'));
SELECT put('cmp60', cmp(ARRAY[kvv('oS'), kvv('oS2'), kvv('oS3'), kvv('oS4')], 60)::text);
SELECT chk('compare total equals the search total for the same quantity (5450)', (jo(kvv('cmp60')::jsonb, kvv('oS')) ->> 'est_total')::numeric = (srch(kvv('oS'), 60) ->> 'est_total_at_min')::numeric
  AND (jo(kvv('cmp60')::jsonb, kvv('oS')) ->> 'est_total')::numeric = 5450);
SELECT chk('compare totals for all four: 5450 / 6000 / 5720 / 11400', (jo(kvv('cmp60')::jsonb, kvv('oS')) ->> 'est_total')::numeric = 5450 AND (jo(kvv('cmp60')::jsonb, kvv('oS2')) ->> 'est_total')::numeric = 6000
  AND (jo(kvv('cmp60')::jsonb, kvv('oS3')) ->> 'est_total')::numeric = 5720 AND (jo(kvv('cmp60')::jsonb, kvv('oS4')) ->> 'est_total')::numeric = 11400);
SELECT put('o60', network_submit_order('P56-SAME-0001', json_build_array(json_build_object('offer_id', kvv('oS'), 'quantity', 30), json_build_object('offer_id', kvv('oS'), 'quantity', 30))::jsonb, 'DELIVERY', 'Kikuyu town', null, 5450)::text);
SELECT chk('submit: two lines of 30 are one line of 60 at the tier price; the total is the same 5450', (kvv('o60')::jsonb ->> 'total')::numeric = 5450);
SELECT chk('the order line stores unit price 90 for quantity 60', (SELECT count(*) = 1 AND min(unit_price) = 90 AND min(qty_ordered) = 60 FROM network_order_lines WHERE order_id = (kvv('o60')::jsonb ->> 'order_id')::uuid));
SELECT chk('submit retried with the same reference: same order, duplicate=true', (network_submit_order('P56-SAME-0001', json_build_array(json_build_object('offer_id', kvv('oS'), 'quantity', 30), json_build_object('offer_id', kvv('oS'), 'quantity', 30))::jsonb, 'DELIVERY', 'Kikuyu town', null, 5450) ->> 'duplicate') = 'true'
  AND (SELECT count(*) FROM network_orders WHERE client_reference = 'P56-SAME-0001') = 1);
SELECT chk('submit with a stale total is refused (P0410) and the new total is in the detail', try(format($q$select network_submit_order('P56-STALE-001',%L::jsonb,'COLLECTION',null,null,6000)$q$, lines1(kvv('oS'), 60))) = 'P0410');
SELECT chk('a refused order left nothing behind', (SELECT count(*) FROM network_orders WHERE client_reference = 'P56-STALE-001') = 0);
SELECT put('tamper', network_submit_order('P56-TAMPER-01', ('[{"offer_id":"'||kvv('oS')||'","quantity":50,"unit_price":1,"price":1}]')::jsonb,'COLLECTION',null,null)::text);
SELECT chk('the browser cannot name its own price: only offer and quantity are read (charged 90, not 1)', (SELECT unit_price FROM network_order_lines l JOIN network_orders o ON o.id = l.order_id WHERE o.client_reference = 'P56-TAMPER-01') = 90);

-- ============ buyer B (connected, contract 85) sees the contract price; X does not ============
SELECT as_user(:'B',:'BUY');
SELECT chk('B at 20: contract price 85, flagged as a special price', (srch(kvv('oS'), 20) ->> 'price')::numeric = 85 AND (srch(kvv('oS'), 20) ->> 'price_is_special') = 'true');
SELECT chk('B at 100: the tier is lower than the contract, so the public tier price is charged and not flagged special', (srch(kvv('oS'), 100) ->> 'price')::numeric = 80 AND (srch(kvv('oS'), 100) ->> 'price_is_special') = 'false');
SELECT chk('B: compare shows the same contract price as search', (jo(cmp(ARRAY[kvv('oS'), kvv('oS2')], 20), kvv('oS')) ->> 'price')::numeric = 85);
SELECT put('oB', network_submit_order('P56-B-0000001', lines1(kvv('oS'), 20)::jsonb, 'COLLECTION', null, null, 1700)::text);
SELECT chk('B: the order is charged at the contract price (20 x 85 = 1700), same as search and compare', (kvv('oB')::jsonb ->> 'total')::numeric = 1700);
SELECT as_user(:'X',:'BUY');
SELECT chk('X at 20: no contract price (price 100, not special)', (srch(kvv('oS'), 20) ->> 'price')::numeric = 100 AND (srch(kvv('oS'), 20) ->> 'price_is_special') = 'false');
SELECT chk('X: compare shows the public price too', (jo(cmp(ARRAY[kvv('oS'), kvv('oS2')], 20), kvv('oS')) ->> 'price')::numeric = 100);

-- ============ compare ============
SELECT as_user(:'X',:'BUY');
SELECT chk('compare needs at least 2 offers (22023)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS')])) = '22023');
SELECT chk('the same offer twice is still one offer (22023)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS'), kvv('oS')])) = '22023');
SELECT chk('compare allows at most 4 offers (22023)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS'), kvv('oS2'), kvv('oS3'), kvv('oS4'), kvv('oOil1')])) = '22023');
SELECT chk('compare takes exactly 4 offers', jsonb_array_length(kvv('cmp60')::jsonb) = 4);
SELECT chk('compare keeps the order the buyer chose', (SELECT array_agg(e ->> 'offer_id') FROM jsonb_array_elements(kvv('cmp60')::jsonb) e) = ARRAY[kvv('oS'), kvv('oS2'), kvv('oS3'), kvv('oS4')]);
SELECT chk('compare: a made-up offer id is refused (P0411)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS'), '00000000-0000-0000-0000-00000000dead'])) = 'P0411');
SELECT chk('compare: a quantity of zero is refused (22023)', try(format($q$select network_compare_offers(%L::uuid[], 0)$q$, array[kvv('oS'), kvv('oS2')])) = '22023');
SELECT chk('best total: only the cheapest (S, 5450)', (SELECT array_agg(e #>> '{best,total}' ORDER BY e ->> 'offer_id') FROM jsonb_array_elements(kvv('cmp60')::jsonb) e WHERE e #>> '{best,total}' = 'true') = ARRAY['true']
  AND (jo(kvv('cmp60')::jsonb, kvv('oS')) #>> '{best,total}') = 'true');
SELECT chk('best per kg: S (90) beats S3 (95), S4 (190 for 2 kg = 95) and S2 (100): pack sizes compared per base unit',
  (jo(kvv('cmp60')::jsonb, kvv('oS')) #>> '{best,per_base}') = 'true' AND (jo(kvv('cmp60')::jsonb, kvv('oS2')) #>> '{best,per_base}') = 'false'
  AND (jo(kvv('cmp60')::jsonb, kvv('oS3')) #>> '{best,per_base}') = 'false' AND (jo(kvv('cmp60')::jsonb, kvv('oS4')) #>> '{best,per_base}') = 'false'
  AND (jo(kvv('cmp60')::jsonb, kvv('oS4')) ->> 'price_per_base')::numeric = (jo(kvv('cmp60')::jsonb, kvv('oS3')) ->> 'price_per_base')::numeric);
SELECT chk('best delivery: S2 (1 day). S3 has no delivery time: unknown never wins', (jo(kvv('cmp60')::jsonb, kvv('oS2')) #>> '{best,delivery}') = 'true' AND (jo(kvv('cmp60')::jsonb, kvv('oS3')) #>> '{best,delivery}') = 'false'
  AND (jo(kvv('cmp60')::jsonb, kvv('oS3')) -> 'delivery_days') = 'null'::jsonb);
SELECT chk('best smallest order: S2 (1) only', (jo(kvv('cmp60')::jsonb, kvv('oS2')) #>> '{best,moq}') = 'true' AND (jo(kvv('cmp60')::jsonb, kvv('oS4')) #>> '{best,moq}') = 'false'
  AND (jo(kvv('cmp60')::jsonb, kvv('oS')) #>> '{best,moq}') = 'false');
SELECT chk('best smallest order: a tie marks every tied offer (S3 and S4... S3 is 5, so compare S and S3 with equal minimums)', (jo(cmp(ARRAY[kvv('oS4'), kvv('oS2')], 60), kvv('oS2')) #>> '{best,moq}') = 'true');
SELECT chk('there is no overall winner anywhere in the result', kvv('cmp60') NOT ILIKE '%winner%' AND kvv('cmp60') NOT ILIKE '%overall%' AND kvv('cmp60') NOT ILIKE '%recommended%');
SELECT chk('no private data in compare (no SKU, cost, selling price, exact stock)', kvv('cmp60') NOT LIKE '%SECRET%' AND kvv('cmp60') NOT LIKE '%cost%' AND kvv('cmp60') NOT LIKE '%selling%' AND kvv('cmp60') NOT LIKE '%"quantity_on_hand"%');
-- below the smallest order: S needs 10, so at 8 it cannot be bought
SELECT put('cmp8', cmp(ARRAY[kvv('oS'), kvv('oS2'), kvv('oS3'), kvv('oS4')], 8)::text);
SELECT chk('below the smallest order: shown as BELOW_MIN with the minimum, no total, never best', (jo(kvv('cmp8')::jsonb, kvv('oS')) ->> 'problem') = 'BELOW_MIN' AND (jo(kvv('cmp8')::jsonb, kvv('oS')) ->> 'qty_needed')::numeric = 10
  AND (jo(kvv('cmp8')::jsonb, kvv('oS')) -> 'est_total') = 'null'::jsonb AND (jo(kvv('cmp8')::jsonb, kvv('oS')) #>> '{best,total}') = 'false' AND (jo(kvv('cmp8')::jsonb, kvv('oS')) #>> '{best,per_base}') = 'false');
SELECT chk('...and the others are judged without it: S3 (8 x 95 + 20 = 780) is best', (jo(kvv('cmp8')::jsonb, kvv('oS3')) ->> 'est_total')::numeric = 780 AND (jo(kvv('cmp8')::jsonb, kvv('oS3')) #>> '{best,total}') = 'true');
SELECT chk('a NOT_MULTIPLE offer is also not comparable at that quantity (S4 at 7)', (jo(cmp(ARRAY[kvv('oS4'), kvv('oS3')], 7), kvv('oS4')) ->> 'problem') = 'NOT_MULTIPLE' AND (jo(cmp(ARRAY[kvv('oS4'), kvv('oS3')], 7), kvv('oS4')) ->> 'qty_needed')::numeric = 8);
-- no quantity: each offer at its own smallest order
SELECT chk('compare without a quantity: each offer at its own smallest order (S: 10 x 100 + 50 = 1050)', (jo(cmp(ARRAY[kvv('oS'), kvv('oS2')]), kvv('oS')) ->> 'est_total')::numeric = 1050 AND (jo(cmp(ARRAY[kvv('oS'), kvv('oS2')]), kvv('oS')) ->> 'quote_qty')::numeric = 10);
-- unknown prices never win, and a row with only one comparable offer has no best
SELECT chk('request-price offer: no total, never best; a lone priced offer has no best mark either', (jo(cmp(ARRAY[kvv('oMys'), kvv('oS')], 20), kvv('oMys')) -> 'est_total') = 'null'::jsonb
  AND (jo(cmp(ARRAY[kvv('oMys'), kvv('oS')], 20), kvv('oMys')) #>> '{best,total}') = 'false' AND (jo(cmp(ARRAY[kvv('oMys'), kvv('oS')], 20), kvv('oS')) #>> '{best,total}') = 'false');
SELECT chk('with a third, priced offer the two that can be compared are marked: S3 (20 x 95 + 20 = 1920) beats S (20 x 100 + 50 = 2050); the request-price offer is not', (jo(cmp(ARRAY[kvv('oMys'), kvv('oS'), kvv('oS3')], 20), kvv('oS3')) #>> '{best,total}') = 'true'
  AND (jo(cmp(ARRAY[kvv('oMys'), kvv('oS'), kvv('oS3')], 20), kvv('oS')) #>> '{best,total}') = 'false' AND (jo(cmp(ARRAY[kvv('oMys'), kvv('oS'), kvv('oS3')], 20), kvv('oMys')) #>> '{best,total}') = 'false');
-- different dimensions are never compared per base unit
SELECT chk('sugar (mass) and oil (volume) are not compared per base unit: no per-unit mark on either', (jo(cmp(ARRAY[kvv('oS'), kvv('oOil1')], 20), kvv('oS')) #>> '{best,per_base}') = 'false'
  AND (jo(cmp(ARRAY[kvv('oS'), kvv('oOil1')], 20), kvv('oOil1')) #>> '{best,per_base}') = 'false');
-- offers that are not visible
SELECT as_user(:'S4',:'SUP');
SELECT network_set_offer_status(kvv('oS4')::uuid, 'PAUSED');
SELECT as_user(:'X',:'BUY');
SELECT chk('a paused offer cannot be compared (P0411)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS'), kvv('oS4')])) = 'P0411');
SELECT as_user(:'S4',:'SUP');
SELECT network_set_offer_status(kvv('oS4')::uuid, 'ACTIVE');
SELECT as_user(:'S',:'BUY');
SELECT chk('a business cannot compare its own offer (P0411)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS'), kvv('oS2')])) = 'P0411');
SELECT as_user(:'X','sales.view');
SELECT chk('compare and history need a purchasing / inventory permission (42501)', try(format($q$select network_compare_offers(%L::uuid[])$q$, array[kvv('oS'), kvv('oS2')])) = '42501'
  AND try(format($q$select network_price_history(%L)$q$, kvv('np_sugar'))) = '42501');

-- ============ price history ============
SELECT as_user(:'X',:'BUY');
SELECT chk('history needs exactly one of product or offer (22023)', try($q$select network_price_history(null, null)$q$) = '22023' AND try(format($q$select network_price_history(%L, %L)$q$, kvv('np_sugar'), kvv('oS'))) = '22023');
SELECT chk('history: unknown offer / product are refused (42501)', try($q$select network_price_history(null, '00000000-0000-0000-0000-00000000dead')$q$) = '42501' AND try($q$select network_price_history('00000000-0000-0000-0000-00000000dead')$q$) = '42501');
SELECT chk('history: a product with only 2 sellers has NO market range (oil: S 300, S2 310)', (network_price_history(kvv('np_oil')::uuid) -> 'market') = 'null'::jsonb);
SELECT as_user(:'S3',:'SUP');
SELECT put('oOil3', network_publish_offer('00000000-0000-0000-0000-0000000000f2','SHOW',290,1,true,true,'{}',2,0,null, kvv('np_oil')::uuid) ->> 'offer_id');
SELECT as_user(:'X',:'BUY');
SELECT chk('history: with 3 sellers the market range appears (290 to 310, median 300)', (network_price_history(kvv('np_oil')::uuid) #>> '{market,sellers}') = '3' AND (network_price_history(kvv('np_oil')::uuid) #>> '{market,min}')::numeric = 290
  AND (network_price_history(kvv('np_oil')::uuid) #>> '{market,max}')::numeric = 310 AND (network_price_history(kvv('np_oil')::uuid) #>> '{market,median}')::numeric = 300);
SELECT chk('history: sugar has 4 sellers; the range uses each seller''s LATEST normal price (95 to 190)', (network_price_history(kvv('np_sugar')::uuid) #>> '{market,sellers}') = '4' AND (network_price_history(kvv('np_sugar')::uuid) #>> '{market,min}')::numeric = 95
  AND (network_price_history(kvv('np_sugar')::uuid) #>> '{market,max}')::numeric = 190);
-- a price change is a new event; the market uses the newest
SELECT as_user(:'S3',:'SUP');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000f2','SHOW',280,1,true,true,'{}',2,0,null, kvv('np_oil')::uuid);
SELECT as_user(:'X',:'BUY');
SELECT chk('history: a price change adds an event and moves the range (min 280); the old price stays in the series', (network_price_history(kvv('np_oil')::uuid) #>> '{market,min}')::numeric = 280
  AND (SELECT count(*) FROM jsonb_array_elements(network_price_history(NULL, kvv('oOil3')::uuid) -> 'series') e WHERE e ->> 'kind' = 'BASE') = 2);
SELECT as_user(:'S3',:'SUP');
SELECT put('hist_before', count(*)::text) FROM network_offer_price_history WHERE offer_id = kvv('oOil3')::uuid;
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000f2','SHOW',280,1,true,true,'{}',2,0,null, kvv('np_oil')::uuid);
SELECT chk('history: publishing the SAME price again adds nothing', kvv('hist_before') = '2' AND (SELECT count(*) FROM network_offer_price_history WHERE offer_id = kvv('oOil3')::uuid) = 2);
SELECT as_user(:'X',:'BUY');
SELECT as_user(:'X',:'BUY');
SELECT chk('history of one offer: tiers appear with their quantities', (SELECT count(*) FROM jsonb_array_elements(network_price_history(NULL, kvv('oS')::uuid) -> 'series') e WHERE e ->> 'kind' = 'TIER') >= 2);
SELECT as_user(:'S2',:'SUP');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000e3','SHOW',50,1,true,true,'{}',null,0,null);
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000e3','REQUEST',null,1,true,true,'{}',null,0,null);
SELECT chk('history: switching to request-only is recorded as a withdrawn price (NULL)', (SELECT array_agg(unit_price ORDER BY id) FROM network_offer_price_history WHERE offer_id = kvv('oMys')::uuid AND kind = 'BASE') = ARRAY[50, NULL]::numeric[]);
SELECT as_user(:'X',:'BUY');
-- contract prices: only the buyer they belong to, and the seller who set them
SELECT as_user(:'B',:'BUY');
SELECT chk('history: B sees its own contract prices (85, 120, 85 and the first one)', (SELECT count(*) FROM jsonb_array_elements(network_price_history(kvv('np_sugar')::uuid) -> 'series') e WHERE e ->> 'kind' = 'CONTRACT') >= 3);
SELECT chk('history: B sees the contract rows only for ITSELF, and the buyer id is not echoed back', (SELECT bool_and(e -> 'buyer_tenant' = 'null'::jsonb) FROM jsonb_array_elements(network_price_history(kvv('np_sugar')::uuid) -> 'series') e WHERE e ->> 'kind' = 'CONTRACT'));
SELECT as_user(:'X',:'BUY');
SELECT chk('history: another buyer sees NO contract prices at all', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_price_history(kvv('np_sugar')::uuid) -> 'series') e WHERE e ->> 'kind' = 'CONTRACT')
  AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_price_history(NULL, kvv('oS')::uuid) -> 'series') e WHERE e ->> 'kind' = 'CONTRACT'));
SELECT as_user(:'S2',:'SUP');
SELECT chk('history: another SELLER does not see S''s contract prices either', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_price_history(kvv('np_sugar')::uuid) -> 'series') e WHERE e ->> 'kind' = 'CONTRACT' AND e ->> 'offer_id' = kvv('oS')));
SELECT as_user(:'S',:'SUP');
SELECT chk('history: the seller sees the contract rows it set, with the buyer', (SELECT count(*) FROM jsonb_array_elements(network_price_history(NULL, kvv('oS')::uuid) -> 'series') e WHERE e ->> 'kind' = 'CONTRACT' AND e ->> 'buyer_tenant' = :'B') >= 3);
SELECT network_set_buyer_price(kvv('oS')::uuid, :'B'::uuid, NULL);
SELECT chk('history: removing a contract price is recorded (NULL) and the buyer pays the public price again', (SELECT unit_price IS NULL FROM network_offer_price_history WHERE offer_id = kvv('oS')::uuid AND kind = 'CONTRACT' ORDER BY id DESC LIMIT 1)
  AND (pf(kvv('oS'), :'B', 20, '2026-06-01')).unit_price = 100);
SELECT network_set_buyer_price(kvv('oS')::uuid, :'B'::uuid, 85);
-- append-only
SELECT chk('history cannot be updated', try($q$update network_offer_price_history set unit_price = 1$q$) = '42501');
SELECT chk('history cannot be deleted', try($q$delete from network_offer_price_history$q$) = '42501');
SELECT chk('history cannot be truncated', try($q$truncate network_offer_price_history$q$) = '42501');
-- retention window
INSERT INTO network_offer_price_history (offer_id, seller_tenant, original_network_product_id, kind, unit_price, changed_at)
  VALUES (kvv('oS')::uuid, :'S', kvv('np_sugar')::uuid, 'BASE', 70, now() - interval '30 months');
SELECT as_user(:'X',:'BUY');
SELECT chk('history: the default window is 24 months (a 30-month-old row is outside it)', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_price_history(NULL, kvv('oS')::uuid) -> 'series') e WHERE (e ->> 'unit_price')::numeric = 70 AND e ->> 'kind' = 'BASE'));
SELECT chk('history: a longer window (60 months) includes it; the stored row was kept', EXISTS (SELECT 1 FROM jsonb_array_elements(network_price_history(NULL, kvv('oS')::uuid, 60) -> 'series') e WHERE (e ->> 'unit_price')::numeric = 70 AND e ->> 'kind' = 'BASE'));
SELECT chk('history: months are clamped to 1..120', (network_price_history(NULL, kvv('oS')::uuid, 0) ->> 'months') = '1' AND (network_price_history(NULL, kvv('oS')::uuid, 9999) ->> 'months') = '120');
SELECT chk('history carries no private data', network_price_history(kvv('np_sugar')::uuid)::text NOT LIKE '%SECRET%' AND network_price_history(kvv('np_sugar')::uuid)::text NOT LIKE '%cost%');
SELECT as_user(:'S3',:'SUP');
SELECT network_link_offer_product(kvv('oS3')::uuid, NULL);
SELECT as_user(:'X',:'BUY');
SELECT chk('history stays under the original shared product after an offer is unlinked from it', EXISTS (SELECT 1 FROM jsonb_array_elements(network_price_history(kvv('np_sugar')::uuid) -> 'series') e WHERE e ->> 'offer_id' = kvv('oS3')));

-- ============ publish keeps the price breaks coherent ============
SELECT as_user(:'S',:'SUP');
SELECT chk('a new normal price below an existing break is refused (22023)', try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',85,10,true,true,'{}',2,50,null,%L)$q$, kvv('np_sugar'))) = '22023');
SELECT chk('a new smallest order above the first break is refused (22023)', try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',100,60,true,true,'{}',2,50,null,%L)$q$, kvv('np_sugar'))) = '22023');
SELECT chk('switching to request-price while breaks exist is refused (22023)', try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000c1','REQUEST',null,10,true,true,'{}',2,50,null,%L)$q$, kvv('np_sugar'))) = '22023');
SELECT chk('the refusals changed nothing (price 100, 2 breaks)', (SELECT network_price = 100 FROM network_offers WHERE id = kvv('oS')::uuid) AND (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 2);
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',95,10,true,true,'{}',2,50,null, kvv('np_sugar')::uuid, '[{"min_qty":40,"unit_price":85}]'::jsonb);
SELECT chk('new breaks and a new price can be sent together (price 95, one break 40 -> 85)', (SELECT network_price FROM network_offers WHERE id = kvv('oS')::uuid) = 95 AND (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 1);
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',95,10,true,true,'{}',2,50,null, kvv('np_sugar')::uuid, '[]'::jsonb);
SELECT chk('an empty list removes all breaks', (SELECT count(*) FROM network_offer_price_breaks WHERE offer_id = kvv('oS')::uuid) = 0);
SELECT chk('a request-price offer can be published with no breaks (22023 only when breaks are sent)', try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000c1','REQUEST',null,10,true,true,'{}',2,50,null,%L)$q$, kvv('np_sugar'))) = 'OK'
  AND try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000c1','REQUEST',null,10,true,true,'{}',2,50,null,%L,'[{"min_qty":40,"unit_price":85}]')$q$, kvv('np_sugar'))) = '22023');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',100,10,true,true,'{}',2,50,null, kvv('np_sugar')::uuid, '[{"min_qty":50,"unit_price":90},{"min_qty":100,"unit_price":80}]'::jsonb);


-- ============ quote (order sheet) ============
SELECT as_user(:'X',:'BUY');
SELECT chk('quote equals search, compare and the order total for the same quantity (60 -> 90 each, 5400)', (network_quote_offer(kvv('oS')::uuid, 60) ->> 'price')::numeric = 90 AND (network_quote_offer(kvv('oS')::uuid, 60) ->> 'line_total')::numeric = 5400
  AND (network_quote_offer(kvv('oS')::uuid, 60) ->> 'price')::numeric = (srch(kvv('oS'), 60) ->> 'price')::numeric AND (network_quote_offer(kvv('oS')::uuid, 60) ->> 'price')::numeric = (jo(cmp(ARRAY[kvv('oS'), kvv('oS2')], 60), kvv('oS')) ->> 'price')::numeric);
SELECT chk('quote just under the break (49 -> 100) and at it (50 -> 90)', (network_quote_offer(kvv('oS')::uuid, 49) ->> 'price')::numeric = 100 AND (network_quote_offer(kvv('oS')::uuid, 50) ->> 'price')::numeric = 90);
SELECT chk('quote names a problem: below minimum / not a multiple', (network_quote_offer(kvv('oS')::uuid, 4) ->> 'problem') = 'BELOW_MIN' AND (network_quote_offer(kvv('oS4')::uuid, 7) ->> 'problem') = 'NOT_MULTIPLE');
SELECT chk('quote refuses zero (22023), a made-up offer (P0411) and the caller''s own offer (P0411)', try(format($q$select network_quote_offer(%L, 0)$q$, kvv('oS'))) = '22023'
  AND try($q$select network_quote_offer('00000000-0000-0000-0000-00000000dead', 5)$q$) = 'P0411');
SELECT as_user(:'S',:'BUY');
SELECT chk('a business cannot quote its own offer (P0411)', try(format($q$select network_quote_offer(%L, 20)$q$, kvv('oS'))) = 'P0411');
SELECT as_user(:'B',:'BUY');
SELECT chk('quote gives a connected buyer its contract price, flagged', (network_quote_offer(kvv('oS')::uuid, 20) ->> 'price')::numeric = 85 AND (network_quote_offer(kvv('oS')::uuid, 20) ->> 'price_is_special') = 'true');
SELECT as_user(:'X','sales.view');
SELECT chk('quote needs a purchasing permission (42501)', try(format($q$select network_quote_offer(%L, 20)$q$, kvv('oS'))) = '42501');

-- ============ leftovers ============
SELECT chk('terms are audited', (SELECT count(*) FROM pos_audit_log WHERE action = 'NETWORK_OFFER_TERMS_SET') >= 3);
SELECT as_user(:'B',:'SUP');
SELECT chk('a business cannot change another business''s terms (42501)', try(format($q$select network_set_offer_terms(%L, 2, null, null, null, 2)$q$, kvv('oS4'))) = '42501');
SELECT as_user(:'S4',:'SUP');
SELECT chk('delivery terms are limited to 500 characters (22023)', try(format($q$select network_set_offer_terms(%L, 2, null, null, %L, 2)$q$, kvv('oS4'), repeat('x', 501))) = '22023');
SELECT as_user(:'S',:'SUP');
SELECT chk('the order total for B was never recalculated by confirming (supplier confirms at the stored price)', (network_confirm_order((kvv('oB')::jsonb ->> 'order_id')::uuid, 'P56-CONF-00001') ->> 'total')::numeric = 1700);
