-- Scenarios for phase55 (shared catalogue) on a SCRATCH database (run by phase55_run.sh). Results land in t_res.
CREATE TABLE t_res (n serial, name text, ok boolean);
CREATE TABLE kv (k text PRIMARY KEY, v text);
GRANT ALL ON t_res, kv TO PUBLIC; GRANT USAGE ON SEQUENCE t_res_n_seq TO PUBLIC;
CREATE FUNCTION chk(p_name text, p_ok boolean) RETURNS void LANGUAGE sql AS $$ INSERT INTO t_res(name, ok) VALUES (p_name, coalesce(p_ok, false)) $$;
CREATE FUNCTION try(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION kvv(p text) RETURNS text LANGUAGE sql AS $$ SELECT v FROM kv WHERE k = p $$;
CREATE FUNCTION as_user(t text, perms text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('test.tenant', t, false), set_config('test.perms', perms, false) $$;
CREATE FUNCTION put(k text, v text) RETURNS void LANGUAGE sql AS $$ INSERT INTO kv VALUES (k, v) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v $$;
GRANT EXECUTE ON FUNCTION chk(text, boolean), try(text), kvv(text), as_user(text, text), put(text, text) TO PUBLIC;

\set S  '00000000-0000-0000-0000-0000000000a1'
\set B  '00000000-0000-0000-0000-0000000000a2'
\set S2 '00000000-0000-0000-0000-0000000000a3'
\set X  '00000000-0000-0000-0000-0000000000a4'
\set SUP 'products.manage,sales.create,sales.view,inventory.view,settings.manage'
\set BUY 'purchases.create,inventory.view,inventory.receive'

INSERT INTO pos_tenants VALUES (:'S','Mwangi Wholesalers','0700000001','approved'),(:'B','Kikuyu Retail','0700000002','approved'),
  (:'S2','Limuru Traders','0700000003','approved'),(:'X','Other Shop','0700000004','approved');
INSERT INTO lb_product_categories VALUES ('00000000-0000-0000-0000-00000000ca01','Groceries');
INSERT INTO lb_product_units VALUES ('00000000-0000-0000-0000-00000000de01','Bottle','BTL');
INSERT INTO lb_warehouses VALUES ('00000000-0000-0000-0000-0000000000d1',:'S',true),('00000000-0000-0000-0000-0000000000d2',:'S2',true),('00000000-0000-0000-0000-0000000000d3',:'B',true);
-- S products: c1 oil 2L (50 in stock, private carton barcode), c2 out-of-stock (shows stock), c3 out-of-stock (hides stock), c4 sugar (private GTIN 4006381333931), c5 second oil item
-- S2 products: e1 oil 2L.   B: b1 own item.
INSERT INTO lb_products (id, tenant_id, track_inventory, reorder_level, name, barcode, category_id, unit_id, sku, cost_price, selling_price, is_active) VALUES
 ('00000000-0000-0000-0000-0000000000c1',:'S',true,5,'Fresh Fri Oil 2L (shop)','INTERNAL-OIL','00000000-0000-0000-0000-00000000ca01','00000000-0000-0000-0000-00000000de01','SECRET-SKU-1',400,650,'active'),
 ('00000000-0000-0000-0000-0000000000c2',:'S',true,5,'Out Shown Item',NULL,NULL,NULL,'SECRET-SKU-2',10,20,'active'),
 ('00000000-0000-0000-0000-0000000000c3',:'S',true,5,'Out Hidden Item',NULL,NULL,NULL,'SECRET-SKU-3',10,20,'active'),
 ('00000000-0000-0000-0000-0000000000c4',:'S',true,5,'Sugar 1kg (shop)','4006381333931',NULL,NULL,'SECRET-SKU-4',100,140,'active'),
 ('00000000-0000-0000-0000-0000000000c5',:'S',true,5,'Oil 2L second item',NULL,NULL,NULL,'SECRET-SKU-5',400,650,'active'),
 ('00000000-0000-0000-0000-0000000000e1',:'S2',true,5,'Fresh Fri Cooking Oil 2 Litres','ZZ-S2-OIL',NULL,NULL,'SECRET-SKU-E1',380,600,'active'),
 ('00000000-0000-0000-0000-0000000000b1',:'B',true,1,'Buyer Own Item',NULL,NULL,NULL,'BUYER-SKU',5,9,'active');
INSERT INTO lb_product_barcodes (tenant_id, product_id, barcode) VALUES (:'S','00000000-0000-0000-0000-0000000000c1','5012345678900');   -- S's carton barcode for the oil
INSERT INTO lb_inventory (tenant_id, warehouse_id, product_id, quantity) VALUES
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c1',50),
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c2',0),
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c3',0),
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c4',80),
 (:'S','00000000-0000-0000-0000-0000000000d1','00000000-0000-0000-0000-0000000000c5',30),
 (:'S2','00000000-0000-0000-0000-0000000000d2','00000000-0000-0000-0000-0000000000e1',70);

-- ============ locking and grants ============
SELECT chk('new tables: RLS on', (SELECT bool_and(relrowsecurity) FROM pg_class WHERE relname IN ('network_categories','network_units','network_brands','network_products','network_product_barcodes','network_catalogue_reviews')) AND (SELECT count(*) FROM pg_class WHERE relname IN ('network_categories','network_units','network_brands','network_products','network_product_barcodes','network_catalogue_reviews')) = 6);
SELECT chk('new tables: no direct access for anon or signed-in users', NOT EXISTS (
  SELECT 1 FROM unnest(ARRAY['network_categories','network_units','network_brands','network_products','network_product_barcodes','network_catalogue_reviews']) t,
              unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE has_table_privilege(r, t, p)));
SELECT chk('internal helpers are not callable from the API', NOT EXISTS (SELECT 1 FROM unnest(ARRAY[
  '_net_norm(text)','_net_gtin14(text)','_net_barcode_clean(text)','_net_product_json(uuid)','_net_catalogue_approve(uuid,text)','_net_catalogue_reject(uuid,text)','_net_product_has_barcode(uuid,text)','_net_product_barcodes(uuid)']) f, unnest(ARRAY['anon','authenticated']) r
  WHERE has_function_privilege(r, f, 'EXECUTE')));
SELECT chk('public functions: signed-in yes, anon no', (SELECT bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE') AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')) FROM pg_proc p WHERE p.proname IN (
  'network_catalogue_lookups','network_search_products','network_get_product','network_match_barcode','network_propose_product','network_request_product_change',
  'network_link_offer_product','network_unlinked_offers','network_publish_offer','network_my_offers','network_search_offers','network_offer_brands','network_offer_suppliers'))   -- by name, so the check still holds after phase56 replaces two signatures
  AND (SELECT count(DISTINCT proname) FROM pg_proc WHERE proname IN ('network_catalogue_lookups','network_search_products','network_get_product','network_match_barcode','network_propose_product','network_request_product_change',
  'network_link_offer_product','network_unlinked_offers','network_publish_offer','network_my_offers','network_search_offers','network_offer_brands','network_offer_suppliers')) = 13);
SELECT chk('exactly one search and one publish function exist (no ambiguous overloads)', (SELECT count(*) FROM pg_proc WHERE proname IN ('network_search_offers','network_publish_offer')) = 2);

-- ============ helpers ============
SELECT chk('GTIN: EAN-13 valid', _net_gtin14('4006381333931') = '04006381333931');
SELECT chk('GTIN: UPC-A and its EAN-13 form give the same code', _net_gtin14('012345678905') = _net_gtin14('0012345678905') AND _net_gtin14('012345678905') = '00012345678905');
SELECT chk('GTIN: EAN-8 valid', _net_gtin14('96385074') IS NOT NULL);
SELECT chk('GTIN: wrong check digit, internal label, short code and letters are NOT gtins', _net_gtin14('4006381333932') IS NULL AND _net_gtin14('ABC-123') IS NULL AND _net_gtin14('12345') IS NULL AND _net_gtin14('40063813339X1') IS NULL AND _net_gtin14(NULL) IS NULL);
SELECT chk('normalise ignores case and punctuation', _net_norm('  Cooking-Oil!! ') = 'cooking oil');
SELECT chk('barcode cleaning follows the app rule', _net_barcode_clean(' 4006381333931 ') = '4006381333931' AND _net_barcode_clean('ab') IS NULL AND _net_barcode_clean('bad code') IS NULL AND _net_barcode_clean(repeat('1',49)) IS NULL);

-- ============ propose ============
SELECT as_user(:'S','sales.view');
SELECT chk('propose needs products.manage', try($q$select network_propose_product('PROP-0000-0001','Cooking Oil')$q$) = '42501');
SELECT as_user(:'S',:'SUP');
SELECT chk('name too short is refused', try($q$select network_propose_product('PROP-0000-0002','x')$q$) = '22023');
SELECT chk('unknown unit is refused', try($q$select network_propose_product('PROP-0000-0003','Cooking Oil',null,null,2,'furlong')$q$) = '22023');
SELECT chk('size without a unit is refused', try($q$select network_propose_product('PROP-0000-0004','Cooking Oil',null,null,2,null)$q$) = '22023');
SELECT chk('bad barcode characters are refused', try($q$select network_propose_product('PROP-0000-0005','Cooking Oil',null,null,null,null,'UNIT',1,null,'bad code!')$q$) = '22023');
SELECT chk('bad pack type is refused', try($q$select network_propose_product('PROP-0000-0006','Cooking Oil',null,null,null,null,'PALLET')$q$) = '22023');
SELECT chk('a reference shorter than 8 characters is refused', try($q$select network_propose_product('short','Cooking Oil')$q$) = '22023');
SELECT chk('nothing was created by the refusals', (SELECT count(*) FROM network_products) = 0);

SELECT put('oil', network_propose_product('PROP-OIL-0001','Cooking Oil','Fresh Fri','Vegetable',2,'L','UNIT',1,(SELECT id FROM network_categories WHERE slug='food-staples'),'4006381333931')::text);
SELECT chk('new product is CREATED in review with a code and the barcode', (kvv('oil')::jsonb ->> 'status') = 'CREATED' AND (kvv('oil')::jsonb #>> '{product,status}') = 'PENDING_REVIEW'
  AND (kvv('oil')::jsonb #>> '{product,network_code}') ~ '^NP-[0-9]{6}$' AND (kvv('oil')::jsonb #>> '{product,brand}') = 'Fresh Fri' AND (kvv('oil')::jsonb #>> '{product,barcodes,0}') = '4006381333931');
SELECT chk('the new brand waits for review', (SELECT status FROM network_brands WHERE name = 'Fresh Fri') = 'PENDING_REVIEW');
SELECT chk('staff queue got NEW_PRODUCT and BRAND_PROPOSAL', (SELECT count(*) FROM network_catalogue_reviews WHERE kind='NEW_PRODUCT' AND status='OPEN') = 1 AND (SELECT count(*) FROM network_catalogue_reviews WHERE kind='BRAND_PROPOSAL') = 1);
SELECT chk('the shared product carries no private data', kvv('oil') NOT LIKE '%SECRET%' AND kvv('oil') NOT LIKE '%cost%' AND kvv('oil') NOT LIKE '%sku%' AND kvv('oil') NOT LIKE '%price%' AND kvv('oil') NOT LIKE '%stock%');
SELECT chk('the barcode is stored as GTIN-14', (SELECT barcode_normalised FROM network_product_barcodes) = '04006381333931');
SELECT chk('proposal is audited', (SELECT count(*) FROM pos_audit_log WHERE action='NETWORK_PRODUCT_PROPOSED') = 1);

-- retries
SELECT put('oil_retry', network_propose_product('PROP-OIL-0001','Cooking Oil','Fresh Fri','Vegetable',2,'L','UNIT',1,(SELECT id FROM network_categories WHERE slug='food-staples'),'4006381333931')::text);
SELECT chk('same reference and request: same product, duplicate=true, nothing new', (kvv('oil_retry')::jsonb ->> 'duplicate') = 'true' AND (kvv('oil_retry')::jsonb #>> '{product,id}') = (kvv('oil')::jsonb #>> '{product,id}') AND (SELECT count(*) FROM network_products) = 1);
SELECT chk('same reference for a different request is refused (P0409)', try($q$select network_propose_product('PROP-OIL-0001','Something Else')$q$) = 'P0409');

-- another business proposes the same product in different words: no twin
SELECT as_user(:'S2',:'SUP');
SELECT put('oil2', network_propose_product('PROP-OIL-0002','  cooking-OIL ','FRESH FRI','vegetable',2.0,'L','UNIT',1)::text);
SELECT chk('same identity from another business returns the existing product', (kvv('oil2')::jsonb ->> 'status') = 'EXISTS' AND (kvv('oil2')::jsonb #>> '{product,id}') = (kvv('oil')::jsonb #>> '{product,id}') AND (SELECT count(*) FROM network_products) = 1);
SELECT put('oil3', network_propose_product('PROP-OIL-0003','Something Different','Other Brand',null,null,null,'UNIT',1,null,'04006381333931')::text);
SELECT chk('same barcode (zero-padded form) for a different identity is a BARCODE_CONFLICT, not a new product', (kvv('oil3')::jsonb ->> 'status') = 'BARCODE_CONFLICT' AND (kvv('oil3')::jsonb ->> 'ok') = 'false'
  AND (kvv('oil3')::jsonb #>> '{product,id}') = (kvv('oil')::jsonb #>> '{product,id}') AND (SELECT count(*) FROM network_products) = 1);
SELECT chk('...and the conflict is queued for staff, and the unrelated brand was NOT created', (SELECT count(*) FROM network_catalogue_reviews WHERE kind='BARCODE_CONFLICT' AND status='OPEN') = 1 AND NOT EXISTS (SELECT 1 FROM network_brands WHERE name='Other Brand'));
SELECT put('oil5l', network_propose_product('PROP-OIL-0005','Cooking Oil','Fresh Fri','Vegetable',5,'L','UNIT',1)::text);
SELECT chk('a different pack size is a different product', (kvv('oil5l')::jsonb ->> 'status') = 'CREATED' AND (kvv('oil5l')::jsonb #>> '{product,id}') <> (kvv('oil')::jsonb #>> '{product,id}'));
SELECT put('generic', network_propose_product('PROP-GEN-0001','Plain Salt',null,null,1,'kg')::text);
SELECT chk('no brand means Generic / Unbranded', (kvv('generic')::jsonb #>> '{product,brand}') = 'Generic / Unbranded');
-- internal labels are not globally unique: two businesses can use the same label for different things
SELECT put('lbl1', network_propose_product('PROP-LBL-0001','Local Item One',null,null,null,null,'UNIT',1,null,'SHELF-001')::text);
SELECT as_user(:'X',:'SUP');
SELECT put('lbl2', network_propose_product('PROP-LBL-0002','Local Item Two',null,null,null,null,'UNIT',1,null,'SHELF-001')::text);
SELECT chk('the same internal label on two different products is allowed and never auto-links', (kvv('lbl1')::jsonb ->> 'status') = 'CREATED' AND (kvv('lbl2')::jsonb ->> 'status') = 'CREATED'
  AND (SELECT count(*) FROM network_product_barcodes WHERE barcode_raw = 'SHELF-001') = 0 AND (SELECT count(*) FROM network_catalogue_reviews WHERE payload ->> 'barcode_label_not_gtin' = 'SHELF-001') = 2);
SELECT chk('the database itself refuses two live products with one identity', try($q$insert into network_products (brand_id,name,identity_key,status) select brand_id,'Dup',identity_key,'ACTIVE' from network_products limit 1$q$) = '23505');
SELECT chk('the database itself refuses one active barcode on two products', try($q$insert into network_product_barcodes (network_product_id,barcode_raw,barcode_normalised) select id,'x','04006381333931' from network_products where name='Plain Salt'$q$) = '23505');

-- ============ browse ============
SELECT as_user(:'B',:'BUY');
SELECT chk('lookups give categories, units and brands', (SELECT jsonb_array_length(network_catalogue_lookups() -> 'categories')) >= 10 AND (SELECT jsonb_array_length(network_catalogue_lookups() -> 'units')) >= 5);
SELECT chk('search by product name', jsonb_array_length(network_search_products('cooking oil')) = 2);
SELECT chk('search by brand', jsonb_array_length(network_search_products('fresh fri')) = 2);
SELECT chk('search by barcode in a different (UPC-style) form finds it', jsonb_array_length(network_search_products('04006381333931')) = 1);
SELECT chk('search by network code', jsonb_array_length(network_search_products(kvv('oil')::jsonb #>> '{product,network_code}')) = 1);
SELECT chk('search with no match is an empty list', network_search_products('zzzzzz') = '[]'::jsonb);
SELECT chk('LIKE wildcards are plain text', network_search_products('%') = '[]'::jsonb);
SELECT chk('category filter', jsonb_array_length(network_search_products(null,(SELECT id FROM network_categories WHERE slug='food-staples'))) = 1);
SELECT chk('brand filter', jsonb_array_length(network_search_products(null,null,(SELECT id FROM network_brands WHERE name='Fresh Fri'))) = 2);
SELECT chk('get product', (network_get_product((kvv('oil')::jsonb #>> '{product,id}')::uuid) ->> 'name') = 'Cooking Oil');
SELECT chk('unknown product is "not found" (42501)', try($q$select network_get_product('00000000-0000-0000-0000-00000000ffff')$q$) = '42501');
SELECT chk('match barcode: known GTIN finds the product', (network_match_barcode('4006381333931') #>> '{product,name}') = 'Cooking Oil' AND (network_match_barcode('4006381333931') ->> 'valid_gtin') = 'true');
SELECT chk('match barcode: unknown valid GTIN gives no product', (network_match_barcode('012345678905') -> 'product') = 'null'::jsonb);
SELECT chk('match barcode: internal label is explained, not matched', (network_match_barcode('SHELF-001') ->> 'valid_gtin') = 'false' AND (network_match_barcode('SHELF-001') -> 'product') = 'null'::jsonb);
SELECT chk('match barcode: junk is refused', try($q$select network_match_barcode('no way!')$q$) = '22023');
SELECT as_user(:'B','sales.view');
SELECT chk('browsing needs a permission', try($q$select network_search_products('oil')$q$) = '42501' AND try($q$select network_catalogue_lookups()$q$) = '42501');

-- ============ link offers ============
SELECT as_user(:'S',:'SUP');
SELECT put('oil_id', kvv('oil')::jsonb #>> '{product,id}');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c1','SHOW',650,1,true,true,'{}',2,0,null);    -- old 10-argument call, no link
SELECT chk('the old 10-argument publish call still works (offer is unlinked)', (SELECT network_product_id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c1') IS NULL);
SELECT chk('unlinked offers worklist lists it, with no suggestion yet', jsonb_array_length(network_unlinked_offers()) = 1 AND (network_unlinked_offers() -> 0 -> 'suggestion') = 'null'::jsonb AND (network_unlinked_offers() -> 0 ->> 'product_name') = 'Fresh Fri Oil 2L (shop)');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c4','SHOW',140,1,true,true,'{}',2,0,null);   -- sugar, private GTIN, not yet in the catalogue
SELECT put('sugar_prop', network_propose_product('PROP-SUG-0001','Sugar',null,null,1,'kg','UNIT',1,null,'4006381333931'||'')::text);
SELECT chk('S cannot propose a second identity on the oil barcode (conflict)', (kvv('sugar_prop')::jsonb ->> 'status') = 'BARCODE_CONFLICT');
SELECT as_user(:'S2',:'SUP');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000e1','SHOW',600,1,true,true,'{}',3,0,null,kvv('oil_id')::uuid);
SELECT chk('publishing with a shared product links it', (SELECT network_product_id::text FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000e1') = kvv('oil_id'));
SELECT chk('my offers shows the catalogue identity', (network_my_offers() -> 0 #>> '{catalogue,name}') = 'Cooking Oil' AND (network_my_offers() -> 0 #>> '{catalogue,brand}') = 'Fresh Fri');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000e1','SHOW',590,1,true,true,'{}',3,0,'edited');
SELECT chk('editing an offer without choosing keeps its link', (SELECT network_product_id::text FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000e1') = kvv('oil_id') AND (SELECT network_price FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000e1') = 590);
SELECT as_user(:'S',:'SUP');
SELECT chk('link: only my own offer (another business offer is "not found")', try(format($q$select network_link_offer_product(%L,%L)$q$, (SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000e1'), kvv('oil_id'))) = '42501');
SELECT put('s_oil_offer', (SELECT id::text FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c1'));
SELECT network_link_offer_product(kvv('s_oil_offer')::uuid, kvv('oil_id')::uuid);
SELECT chk('link an unlinked offer', (SELECT network_product_id::text FROM network_offers WHERE id = kvv('s_oil_offer')::uuid) = kvv('oil_id'));
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c5','SHOW',650,1,true,true,'{}',2,0,null);
SELECT chk('second item of the same seller on the same shared product is refused (P0418) when linking', try(format($q$select network_link_offer_product(%L,%L)$q$, (SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c5'), kvv('oil_id'))) = 'P0418');
SELECT chk('...and when publishing', try(format($q$select network_publish_offer('00000000-0000-0000-0000-0000000000c5','SHOW',650,1,true,true,'{}',2,0,null,%L)$q$, kvv('oil_id'))) = 'P0418');
SELECT chk('cannot link to a product that does not exist', try(format($q$select network_link_offer_product(%L,'00000000-0000-0000-0000-00000000ffff')$q$, kvv('s_oil_offer'))) = '22023');
SELECT network_link_offer_product(kvv('s_oil_offer')::uuid, NULL);
SELECT chk('NULL unlinks', (SELECT network_product_id FROM network_offers WHERE id = kvv('s_oil_offer')::uuid) IS NULL);
SELECT network_link_offer_product((SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c5'), kvv('oil_id')::uuid);
SELECT chk('after unlinking, the other item can take the shared product', (SELECT network_product_id::text FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c5') = kvv('oil_id'));
SELECT network_set_offer_status((SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c5'), 'REMOVED');
SELECT chk('a REMOVED offer frees the shared product', try(format($q$select network_link_offer_product(%L,%L)$q$, kvv('s_oil_offer'), kvv('oil_id'))) = 'OK');
SELECT chk('link and unlink are audited', (SELECT count(*) FROM pos_audit_log WHERE action IN ('NETWORK_OFFER_LINKED','NETWORK_OFFER_UNLINKED')) >= 4);
-- worklist: sugar offer has private GTIN 4006381333931 which now belongs to the oil product, but oil is already linked by S -> no suggestion
SELECT chk('worklist: no suggestion when I already sell that shared product', (SELECT e -> 'suggestion' FROM jsonb_array_elements(network_unlinked_offers()) e WHERE e ->> 'product_name' = 'Sugar 1kg (shop)') = 'null'::jsonb);
SELECT network_link_offer_product(kvv('s_oil_offer')::uuid, NULL);
SELECT chk('worklist: when not yet selling it, the barcode suggests the shared product', (SELECT e #>> '{suggestion,name}' FROM jsonb_array_elements(network_unlinked_offers()) e WHERE e ->> 'product_name' = 'Sugar 1kg (shop)') = 'Cooking Oil');
SELECT chk('worklist shows only my own offers', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_unlinked_offers()) e WHERE e ->> 'product_name' LIKE '%Cooking Oil 2 Litres%'));
SELECT network_link_offer_product(kvv('s_oil_offer')::uuid, kvv('oil_id')::uuid);
SELECT put('chg', network_request_product_change(kvv('oil_id')::uuid, '{"name":"Vegetable Cooking Oil"}'::jsonb, 'typo')::text);
SELECT chk('request a correction queues a CHANGE_REQUEST', (kvv('chg')::jsonb ->> 'ok') = 'true' AND (SELECT count(*) FROM network_catalogue_reviews WHERE kind='CHANGE_REQUEST' AND status='OPEN') = 1);
SELECT chk('an empty correction is refused', try(format($q$select network_request_product_change(%L,'{}'::jsonb)$q$, kvv('oil_id'))) = '22023');

-- ============ search: shared fields, server filters ============
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c2','SHOW',10,1,true,true,'{}',1,0,null);   -- out of stock, stock shown
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000c3','SHOW',10,1,false,true,'{}',1,0,null);  -- out of stock, stock HIDDEN
SELECT as_user(:'S2',:'SUP');
SELECT network_publish_offer('00000000-0000-0000-0000-0000000000e1','SHOW',600,1,true,false,'{}',3,0,null);   -- S2 closed to new buyers
SELECT as_user(:'B',:'BUY');
INSERT INTO kv SELECT 'all', network_search_offers()::text;
SELECT chk('search still returns every live offer (5)', (SELECT jsonb_array_length(kvv('all')::jsonb)) = 5);
SELECT chk('linked offers carry brand, pack and cost per base unit', (SELECT e ->> 'brand' = 'Fresh Fri' AND (e ->> 'net_content_qty')::numeric = 2 AND e ->> 'net_content_unit' = 'L' AND e ->> 'base_dimension' = 'VOLUME'
  AND abs((e ->> 'price_per_base')::numeric - 0.325) < 0.000001 FROM jsonb_array_elements(kvv('all')::jsonb) e WHERE e ->> 'supplier_name' = 'Mwangi Wholesalers' AND e ->> 'network_code' IS NOT NULL));
SELECT chk('unlinked offers have null shared fields', (SELECT bool_and(e -> 'brand' = 'null'::jsonb AND e -> 'price_per_base' = 'null'::jsonb) FROM jsonb_array_elements(kvv('all')::jsonb) e WHERE e ->> 'product_name' = 'Out Shown Item'));
SELECT chk('no SKU, cost or selling price leaks', kvv('all') NOT LIKE '%SECRET-SKU%' AND kvv('all') NOT LIKE '%cost_price%' AND kvv('all') NOT LIKE '%selling_price%' AND kvv('all') NOT LIKE '%"avail%');
SELECT chk('same shared product, two sellers: grouped by product id', jsonb_array_length(network_search_offers(null,null,'relevance',30,0,null,null,false,false,kvv('oil_id')::uuid)) = 2);
SELECT chk('sort by cost per base unit puts the cheaper seller first', (network_search_offers(null,null,'unit_price',30,0,null,null,false,false,kvv('oil_id')::uuid) -> 0 ->> 'supplier_name') = 'Limuru Traders');
SELECT chk('filter by brand', jsonb_array_length(network_search_offers(null,null,'relevance',30,0,(SELECT id FROM network_brands WHERE name='Fresh Fri'))) = 2);
SELECT chk('filter by supplier', jsonb_array_length(network_search_offers(null,null,'relevance',30,0,null,:'S2')) = 1);
SELECT chk('filter by global category', jsonb_array_length(network_search_offers(null,null,'relevance',30,0,null,null,false,false,null,(SELECT id FROM network_categories WHERE slug='food-staples'))) = 2);
SELECT chk('"hide out of stock" drops the shown-out item only; a supplier who hides stock is not filtered (cannot reveal hidden stock)',
  (SELECT bool_and(e ->> 'product_name' <> 'Out Shown Item') FROM jsonb_array_elements(network_search_offers(null,null,'relevance',30,0,null,null,true)) e)
  AND EXISTS (SELECT 1 FROM jsonb_array_elements(network_search_offers(null,null,'relevance',30,0,null,null,true)) e WHERE e ->> 'product_name' = 'Out Hidden Item'));
SELECT chk('server-side filter + paging: page 1 of size 1 with "hide out of stock" is never an out-of-stock row', (network_search_offers(null,null,'relevance',1,0,null,null,true) -> 0 ->> 'stock') IS DISTINCT FROM 'OUT');
SELECT chk('"only ones I can order" drops a closed supplier I am not connected with', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_search_offers(null,null,'relevance',30,0,null,null,false,true)) e WHERE e ->> 'supplier_name' = 'Limuru Traders')
  AND jsonb_array_length(network_search_offers(null,null,'relevance',30,0,null,null,false,true)) = jsonb_array_length(network_search_offers()) - 1);
SELECT chk('search by brand name', jsonb_array_length(network_search_offers('fresh fri')) = 2);
SELECT chk('search by shared barcode (UPC-style form) finds the linked offers', jsonb_array_length(network_search_offers('04006381333931')) >= 2);
SELECT chk('search by the seller carton barcode (lb_product_barcodes)', (network_search_offers('5012345678900') -> 0 ->> 'supplier_name') = 'Mwangi Wholesalers' AND jsonb_array_length(network_search_offers('5012345678900')) = 1);
SELECT chk('search by the private barcode still works', jsonb_array_length(network_search_offers('internal-oil')) = 1);
SELECT chk('SKU is still not searchable', jsonb_array_length(network_search_offers('SECRET-SKU-1')) = 0);
SELECT chk('brand list counts live linked offers', (SELECT (e ->> 'count')::int FROM jsonb_array_elements(network_offer_brands()) e WHERE e ->> 'name' = 'Fresh Fri') = 2);
SELECT chk('supplier list', jsonb_array_length(network_offer_suppliers()) = 2);
SELECT as_user(:'S',:'SUP');
SELECT chk('a supplier does not see its own offers in brand / supplier lists', jsonb_array_length(network_offer_suppliers()) = 1 AND (SELECT (e ->> 'count')::int FROM jsonb_array_elements(network_offer_brands()) e WHERE e ->> 'name' = 'Fresh Fri') = 1);
SELECT as_user(:'B','sales.view');
SELECT chk('search still needs a permission', try($q$select network_search_offers()$q$) = '42501' AND try($q$select network_offer_brands()$q$) = '42501');

-- ============ ordering a linked offer still works (phase36 rules untouched) ============
SELECT as_user(:'B',:'BUY');
SELECT put('o1', network_submit_order('REF-LINK-0001', json_build_array(json_build_object('offer_id',(SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c1'),'quantity',2))::jsonb, 'COLLECTION', null, null)::text);
SELECT chk('ordering a catalogue-linked offer works and prices on the server', (kvv('o1')::jsonb ->> 'status') = 'AWAITING_CONFIRMATION' AND (kvv('o1')::jsonb ->> 'total')::numeric = 1300);

-- ============ staff review helpers ============
SELECT as_user(:'S',:'SUP');
SELECT chk('an ordinary business cannot approve or reject', NOT has_function_privilege('authenticated','_net_catalogue_approve(uuid,text)','EXECUTE') AND NOT has_function_privilege('authenticated','_net_catalogue_reject(uuid,text)','EXECUTE') AND NOT has_function_privilege('anon','_net_catalogue_approve(uuid,text)','EXECUTE'));
SELECT _net_catalogue_approve(kvv('oil_id')::uuid, 'ok');
SELECT chk('approve: ACTIVE, brand ACTIVE, queue item resolved', (SELECT status FROM network_products WHERE id = kvv('oil_id')::uuid) = 'ACTIVE' AND (SELECT status FROM network_brands WHERE name='Fresh Fri') = 'ACTIVE'
  AND (SELECT status FROM network_catalogue_reviews WHERE kind='NEW_PRODUCT' AND product_id = kvv('oil_id')::uuid) = 'RESOLVED');
SELECT chk('approving twice is refused', try(format($q$select _net_catalogue_approve(%L)$q$, kvv('oil_id'))) = '22023');
SELECT chk('reject needs a reason', try(format($q$select _net_catalogue_reject(%L,'')$q$, kvv('oil5l')::jsonb #>> '{product,id}')) = '22023');
-- Option B switch: PENDING products cannot be linked
CREATE OR REPLACE FUNCTION _net_catalogue_requires_approval() RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;
SELECT chk('Option B: a product still in review cannot be linked', try(format($q$select network_link_offer_product(%L,%L)$q$, (SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c2'), (kvv('oil5l')::jsonb #>> '{product,id}'))) = '22023');
SELECT chk('Option B: an approved product passes the approval gate (it then stops only because I already sell it)', try(format($q$select network_link_offer_product(%L,%L)$q$, (SELECT id FROM network_offers WHERE product_id='00000000-0000-0000-0000-0000000000c2'), kvv('oil_id'))) = 'P0418');
SELECT chk('Option B: search hides products in review', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_search_products('cooking oil')) e WHERE e ->> 'status' = 'PENDING_REVIEW'));
CREATE OR REPLACE FUNCTION _net_catalogue_requires_approval() RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT false $$;
SELECT _net_catalogue_reject((kvv('oil5l')::jsonb #>> '{product,id}')::uuid, 'duplicate of 2 L');
SELECT chk('reject: product hidden from search', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(network_search_products('cooking oil')) e WHERE e ->> 'id' = (kvv('oil5l')::jsonb #>> '{product,id}')));
SELECT put('oil_id_before', kvv('oil_id'));
SELECT _net_catalogue_reject(kvv('oil_id')::uuid, 'wrong');
SELECT chk('reject: offers stay live but unlinked, barcode freed', (SELECT count(*) FROM network_offers WHERE network_product_id IS NOT NULL) = 0 AND (SELECT count(*) FROM network_offers WHERE status='ACTIVE') >= 5
  AND (SELECT count(*) FROM network_product_barcodes WHERE status='ACTIVE' AND barcode_normalised='04006381333931') = 0);
SELECT chk('rejected barcode can be proposed again for the right product', (network_propose_product('PROP-REDO-0001','Cooking Oil','Fresh Fri','Vegetable',2,'L','UNIT',1,null,'4006381333931') ->> 'status') = 'CREATED');
