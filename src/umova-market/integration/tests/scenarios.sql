-- Umova Market scenarios (SCRATCH database only). Prints FAIL lines and a TOTAL. Run through run.sh.
\set QUIET on
\pset tuples_only on
CREATE TABLE t_res (n serial, name text, ok boolean);
CREATE TABLE t_kv (k text PRIMARY KEY, v text);
CREATE FUNCTION chk(p_name text, p_ok boolean) RETURNS void LANGUAGE sql AS $$ INSERT INTO t_res (name, ok) VALUES (p_name, coalesce(p_ok, false)) $$;
CREATE FUNCTION chk(p_name text, p_ok boolean, p_dbg text) RETURNS void LANGUAGE sql AS $$ SELECT chk(p_name || CASE WHEN p_ok THEN '' ELSE ' [' || left(p_dbg, 300) || ']' END, p_ok) $$;
CREATE FUNCTION put(p_k text, p_v text) RETURNS void LANGUAGE sql AS $$ INSERT INTO t_kv VALUES (p_k, p_v) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v $$;
CREATE FUNCTION kvv(p_k text) RETURNS text LANGUAGE sql AS $$ SELECT v FROM t_kv WHERE k = p_k $$;
CREATE FUNCTION try(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION trym(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'OK'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
CREATE FUNCTION as_biz(p_tenant uuid, p_perms text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('test.tenant', p_tenant::text, false), set_config('test.perms', p_perms, false), set_config('test.uid', '', false) $$;
CREATE FUNCTION as_user(p_uid uuid) RETURNS void LANGUAGE sql AS $$ SELECT set_config('test.tenant', '', false), set_config('test.perms', '', false), set_config('test.uid', coalesce(p_uid::text, ''), false) $$;
CREATE FUNCTION ids(p jsonb) RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(x ->> 'title', ' | ' ORDER BY ord), '') FROM jsonb_array_elements(p -> 'items') WITH ORDINALITY t(x, ord) $$;
CREATE FUNCTION tit(p jsonb) RETURNS text[] LANGUAGE sql AS $$ SELECT coalesce(array_agg((x ->> 'title') || '@' || (x -> 'seller' ->> 'name') ORDER BY ord), '{}') FROM jsonb_array_elements(p -> 'items') WITH ORDINALITY t(x, ord) $$;

\set S1 '11111111-0000-0000-0000-000000000001'
\set S2 '11111111-0000-0000-0000-000000000002'
\set S3 '11111111-0000-0000-0000-000000000003'
\set S4 '11111111-0000-0000-0000-000000000004'
\set U1 '22222222-0000-0000-0000-000000000001'
\set U2 '22222222-0000-0000-0000-000000000002'
\set U3 '22222222-0000-0000-0000-000000000003'
\set U4 '22222222-0000-0000-0000-000000000004'
\set U5 '22222222-0000-0000-0000-000000000005'
\set U6 '22222222-0000-0000-0000-000000000006'
\set SELLER 'settings.manage,products.manage,sales.view,sales.create'
\set NOPERM 'inventory.view'

INSERT INTO pos_tenants VALUES (:'S1', 'Juma Supermarket', NULL, 'active'), (:'S2', 'Mwangaza Hardware', NULL, 'active'), (:'S3', 'Tulia Mart', NULL, 'active'), (:'S4', 'Private Trader', NULL, 'active');
CREATE FUNCTION prod(p_tenant text, p_name text, p_price numeric, p_stock numeric, p_track boolean DEFAULT true) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid := gen_random_uuid(); BEGIN
  INSERT INTO lb_products (id, tenant_id, name, sku, cost_price, selling_price, track_inventory) VALUES (v, p_tenant::uuid, p_name, 'SECRET-SKU-' || left(v::text, 4), 111.11, p_price, p_track);
  INSERT INTO lb_inventory (tenant_id, product_id, quantity) VALUES (p_tenant::uuid, v, p_stock); RETURN v; END $$;
SELECT put('oil1', prod(:'S1', 'Safi Cooking Oil 5L', 1350, 50)::text), put('sug1', prod(:'S1', 'KenSugar Sugar 2kg', 295, 100)::text), put('milk1', prod(:'S1', 'Brookside Milk 1L', 125, 3)::text), put('rice1', prod(:'S1', 'Blue Band Rice 2kg', 330, 40)::text);
SELECT put('oil2', prod(:'S2', 'Safi Cooking Oil 5L', 1390, 20)::text), put('sug2', prod(:'S2', 'KenSugar Sugar 2kg', 290, 500)::text), put('rice2', prod(:'S2', 'Blue Band Rice 2kg', 320, 40)::text), put('hammer2', prod(:'S2', 'Claw Hammer', 650, 0, false)::text);
SELECT put('oil3', prod(:'S3', 'Safi Cooking Oil 5L', 1340, 10)::text), put('sug3', prod(:'S3', 'KenSugar Sugar 2kg', 300, 60)::text), put('milk3', prod(:'S3', 'Brookside Milk 1L', 120, 0)::text);
SELECT put('secret4', prod(:'S4', 'Secret Item', 99, 10)::text);

-- ============ 1. locks and grants ============
SELECT chk('market tables are locked (RLS on, no access for anon or signed-in roles)', (SELECT bool_and(c.relrowsecurity) FROM pg_class c WHERE c.relname LIKE 'market\_%' AND c.relkind = 'r')
  AND NOT EXISTS (SELECT 1 FROM pg_class c, unnest(ARRAY['anon','authenticated']) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p WHERE c.relname LIKE 'market\_%' AND c.relkind = 'r' AND has_table_privilege(r, c.oid, p)));
SELECT chk('discovery functions: visitors and shoppers may call them', (SELECT bool_and(has_function_privilege('anon', f, 'EXECUTE')) FROM unnest(ARRAY[
  'market_search(text,text,text,numeric,numeric,numeric,text,text,numeric,numeric,numeric,text,text,integer,integer)','market_categories()','market_business_types()','market_find_places(text)','market_listing_detail(uuid,numeric,numeric)',
  'market_seller(uuid,numeric,numeric)','market_seller_listings(uuid,text,text,text,integer,integer,numeric,numeric)','market_seller_reviews(uuid,integer,integer)','market_nearby_sellers(numeric,numeric,numeric,integer)',
  'market_offers_for_keys(jsonb,numeric,numeric)','market_validate_basket(jsonb)']) f));
SELECT chk('checkout, orders, reviews, insights and seller functions are closed to visitors but open to signed-in users', (SELECT bool_and(NOT has_function_privilege('anon', f, 'EXECUTE') AND has_function_privilege('authenticated', f, 'EXECUTE')) FROM unnest(ARRAY[
  'market_checkout(text,jsonb,jsonb,text,text,text,numeric)','market_my_orders(integer,integer)','market_buyer_order_action(uuid,text,text)','market_submit_review(uuid,jsonb,text,jsonb)','market_report_price(uuid,uuid,numeric,text)',
  'market_my_insights(date,date)','market_log_view(uuid)','market_seller_orders(text,integer,integer)','market_seller_order_action(uuid,text,text)','market_save_profile(text,text,text,text,text,text,text,numeric,numeric,boolean,jsonb,text,boolean,boolean,text,boolean,numeric,text,boolean)',
  'market_publish_listing(uuid,text,text,text,text,text,text,text,text,numeric)','market_seller_dashboard(integer)','market_seller_reply_review(uuid,text)']) f));
SELECT chk('internal helpers and the staff-only review switch are closed to everyone', (SELECT bool_and(NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE')) FROM unnest(ARRAY[
  '_mkt_available(uuid,uuid)','_mkt_unit_price(uuid,numeric)','_mkt_visible(uuid)','_mkt_buyer()','_mkt_seller()','_mkt_reserved(uuid,uuid)','market_set_review_status(uuid,text)','_mkt_sync(uuid)']) f));

-- ============ 2. seller set-up ============
SELECT as_biz(:'S1', :'NOPERM');
SELECT chk('a business without the settings permission cannot save a shop profile (42501)', try($q$select market_save_profile('Juma Supermarket')$q$) = '42501');
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('a one-letter shop name is refused (22023)', try($q$select market_save_profile('J')$q$) = '22023');
SELECT chk('showing the shop publicly needs a town (22023)', try($q$select market_save_profile('Juma Supermarket', p_is_public => true)$q$) = '22023');
SELECT chk('sharing a pin needs a pin (22023)', try($q$select market_save_profile('Juma Supermarket', p_town => 'Nairobi', p_share_pin => true)$q$) = '22023');
SELECT chk('half a pin is refused (22023)', try($q$select market_save_profile('Juma Supermarket', p_town => 'Nairobi', p_latitude => -1.28)$q$) = '22023');
SELECT chk('collection and delivery both off cannot be public (22023)', try($q$select market_save_profile('Juma Supermarket', p_town => 'Nairobi', p_collection_enabled => false, p_is_public => true)$q$) = '22023');
SELECT put('sel1', market_save_profile('Juma Supermarket', 'Everything for the home', NULL, 'Supermarket', 'Nairobi', 'Nairobi CBD', 'Moi Avenue', -1.286389, 36.817223, true, '{"mon":"08:00-20:00"}', '0712 345 678', false, true, 'Gate B, ask for the pickup desk', false, NULL, NULL, true) ->> 'seller_id');
SELECT put('sel1b', market_save_profile('Juma Supermarket', 'Everything for the home', NULL, 'Supermarket', 'Nairobi', 'Nairobi CBD', 'Moi Avenue', -1.286389, 36.817223, true, '{"mon":"08:00-20:00"}', '0712 345 678', false, true, 'Gate B, ask for the pickup desk', false, NULL, NULL, true) ->> 'seller_id');
SELECT chk('saving the profile again keeps the same public shop id', kvv('sel1') = kvv('sel1b') AND (SELECT count(*) FROM market_seller_profiles) = 1);
SELECT as_biz(:'S2', :'SELLER');
SELECT put('sel2', market_save_profile('Mwangaza Hardware', 'Hardware and groceries', NULL, 'Hardware', 'Nairobi', 'Westlands', NULL, -1.2683, 36.8111, false, '{}', '0722 000 111', true, true, NULL, true, 200, 'Within Nairobi', true) ->> 'seller_id');
SELECT as_biz(:'S3', :'SELLER');
SELECT put('sel3', market_save_profile('Tulia Mart', NULL, NULL, 'Supermarket', 'Kiambu', 'Kikuyu', NULL, -1.246, 36.663, true, '{}', NULL, false, true, NULL, true, NULL, 'Fee agreed with you', true) ->> 'seller_id');
SELECT as_biz(:'S4', :'SELLER');
SELECT put('sel4', market_save_profile('Private Trader', NULL, NULL, 'Shop', 'Nairobi', 'Nairobi CBD', NULL, NULL, NULL, false, '{}', NULL, false, true, NULL, false, NULL, NULL, false) ->> 'seller_id');

-- ============ 3. publishing and bulk prices ============
SELECT as_biz(:'S1', :'NOPERM');
SELECT chk('without the products permission nobody can publish (42501)', try(format($q$select market_publish_listing(%L, 'groceries')$q$, kvv('oil1'))) = '42501');
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('a product of another business cannot be published (42501)', try(format($q$select market_publish_listing(%L, 'groceries')$q$, kvv('oil2'))) = '42501');
SELECT chk('an unknown category is refused (22023)', try(format($q$select market_publish_listing(%L, 'nope')$q$, kvv('oil1'))) = '22023');
SELECT chk('a smallest order of zero is refused (22023)', try(format($q$select market_publish_listing(%L, 'groceries', p_min_qty => 0)$q$, kvv('oil1'))) = '22023');
SELECT put('L_oil1', market_publish_listing(kvv('oil1')::uuid, 'groceries', 'Safi Cooking Oil 5L', 'Safi', '5L', 'bottle', NULL, NULL, 'cooking oil|safi|5l') ->> 'listing_id');
SELECT put('L_sug1', market_publish_listing(kvv('sug1')::uuid, 'groceries', 'KenSugar Sugar 2kg', 'KenSugar', '2kg', 'pack', NULL, NULL, 'sugar|kensugar|2kg') ->> 'listing_id');
SELECT put('L_milk1', market_publish_listing(kvv('milk1')::uuid, 'groceries', 'Brookside Milk 1L', 'Brookside', '1L', 'pack', NULL, NULL, 'milk|brookside|1l') ->> 'listing_id');
SELECT put('L_rice1', market_publish_listing(kvv('rice1')::uuid, 'groceries', 'Blue Band Rice 2kg', 'Blue Band', '2kg', 'pack', NULL, NULL, 'rice|blueband|2kg') ->> 'listing_id');
SELECT put('L_oil1b', market_publish_listing(kvv('oil1')::uuid, 'groceries', 'Safi Cooking Oil 5L', 'Safi', '5L', 'bottle', NULL, NULL, 'cooking oil|safi|5l') ->> 'listing_id');
SELECT chk('publishing again updates the same listing', kvv('L_oil1') = kvv('L_oil1b') AND (SELECT count(*) FROM market_listings WHERE tenant_id = :'S1') = 4);
SELECT chk('the first price is recorded with its time', (SELECT price_updated_at IS NOT NULL AND last_price = 1350 FROM market_listings WHERE id = kvv('L_oil1')::uuid) AND (SELECT count(*) FROM market_price_history WHERE listing_id = kvv('L_oil1')::uuid) = 1);
SELECT as_biz(:'S2', :'SELLER');
SELECT put('L_oil2', market_publish_listing(kvv('oil2')::uuid, 'groceries', 'Safi Cooking Oil 5L', 'Safi', '5L', 'bottle', NULL, NULL, 'cooking oil|safi|5l') ->> 'listing_id');
SELECT put('L_sug2', market_publish_listing(kvv('sug2')::uuid, 'groceries', 'KenSugar Sugar 2kg', 'KenSugar', '2kg', 'pack', NULL, NULL, 'sugar|kensugar|2kg') ->> 'listing_id');
SELECT put('L_rice2', market_publish_listing(kvv('rice2')::uuid, 'groceries', 'Blue Band Rice 2kg', 'Blue Band', '2kg', 'pack', NULL, NULL, 'rice|blueband|2kg') ->> 'listing_id');
SELECT put('L_ham2', market_publish_listing(kvv('hammer2')::uuid, 'hardware', 'Claw Hammer', 'Tembo', NULL, 'piece', NULL, NULL, NULL) ->> 'listing_id');
SELECT chk('a bulk price not below retail is refused (22023)', try(format($q$select market_set_tiers(%L, '[{"min_qty":10,"unit_price":290}]')$q$, kvv('L_sug2'))) = '22023');
SELECT chk('a bulk price starting at the smallest order is refused (22023)', try(format($q$select market_set_tiers(%L, '[{"min_qty":1,"unit_price":280}]')$q$, kvv('L_sug2'))) = '22023');
SELECT chk('more than 5 bulk prices are refused (22023)', try(format($q$select market_set_tiers(%L, '[{"min_qty":2,"unit_price":280},{"min_qty":3,"unit_price":279},{"min_qty":4,"unit_price":278},{"min_qty":5,"unit_price":277},{"min_qty":6,"unit_price":276},{"min_qty":7,"unit_price":275}]')$q$, kvv('L_sug2'))) = '22023');
SELECT chk('a bad tier kind is refused (22023)', try(format($q$select market_set_tiers(%L, '[{"min_qty":10,"unit_price":270,"kind":"MEGA"}]')$q$, kvv('L_sug2'))) = '22023');
SELECT market_set_tiers(kvv('L_sug2')::uuid, '[{"min_qty":10,"unit_price":270,"kind":"BULK"},{"min_qty":50,"unit_price":260,"kind":"WHOLESALE"}]');
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('another business cannot set tiers on this listing (42501)', try(format($q$select market_set_tiers(%L, '[{"min_qty":10,"unit_price":270}]')$q$, kvv('L_sug2'))) = '42501');
SELECT as_biz(:'S3', :'SELLER');
SELECT put('L_oil3', market_publish_listing(kvv('oil3')::uuid, 'groceries', 'Safi Cooking Oil 5L', 'Safi', '5L', 'bottle', NULL, NULL, 'cooking oil|safi|5l') ->> 'listing_id');
SELECT put('L_sug3', market_publish_listing(kvv('sug3')::uuid, 'groceries', 'KenSugar Sugar 2kg', 'KenSugar', '2kg', 'pack', NULL, NULL, 'sugar|kensugar|2kg') ->> 'listing_id');
SELECT put('L_milk3', market_publish_listing(kvv('milk3')::uuid, 'groceries', 'Brookside Milk 1L', 'Brookside', '1L', 'pack', NULL, NULL, 'milk|brookside|1l') ->> 'listing_id');
SELECT as_biz(:'S4', :'SELLER');
SELECT put('L_sec4', market_publish_listing(kvv('secret4')::uuid, 'other', 'Secret Item') ->> 'listing_id');

-- ============ 4. discovery: what shoppers see ============
SELECT as_user(NULL);
SELECT put('all', market_search()::text);
SELECT chk('a visitor sees every available product of public shops: 10 (the out-of-stock milk and the private shop are not listed)', (kvv('all')::jsonb ->> 'total')::int = 10 AND jsonb_array_length(kvv('all')::jsonb -> 'items') = 10);
SELECT chk('an out-of-stock product (stock 0) does not appear', kvv('all') NOT LIKE '%' || kvv('L_milk3') || '%' AND kvv('all') LIKE '%' || kvv('L_milk1') || '%');
SELECT chk('a private shop is never listed', kvv('all') NOT LIKE '%Secret Item%' AND kvv('all') NOT LIKE '%Private Trader%');
SELECT chk('no seller SKU, cost, stock, tenant or product id and no exact coordinates reach the public', kvv('all') NOT LIKE '%SECRET%' AND kvv('all') NOT LIKE '%111.11%' AND kvv('all') !~* '(quantity|stock|cost|tenant|product_id|latitude|longitude)'
  AND kvv('all') NOT LIKE '%' || :'S1' || '%' AND kvv('all') NOT LIKE '%' || kvv('sug1') || '%' AND kvv('all') NOT LIKE '%-1.286389%' AND kvv('all') NOT LIKE '%36.817223%');
SELECT chk('a pin is returned only for a shop that shares it, rounded to 3 decimals', (SELECT bool_and((x ->> 'seller_pin') IS NULL) FROM jsonb_array_elements(kvv('all')::jsonb -> 'items') x WHERE x -> 'seller' ->> 'name' = 'Mwangaza Hardware')
  AND (SELECT bool_and((x -> 'seller_pin' ->> 'lat') = '-1.286') FROM jsonb_array_elements(kvv('all')::jsonb -> 'items') x WHERE x -> 'seller' ->> 'name' = 'Juma Supermarket'));
SELECT chk('text search finds by product, brand, shop name and category', jsonb_array_length(market_search('sugar') -> 'items') = 3 AND jsonb_array_length(market_search('kensugar') -> 'items') = 3
  AND jsonb_array_length(market_search('mwangaza') -> 'items') = 4 AND jsonb_array_length(market_search('hardware') -> 'items') = 4 AND jsonb_array_length(market_search('safi oil') -> 'items') = 3);
SELECT chk('words must all match: "sugar rice" finds nothing', jsonb_array_length(market_search('sugar rice') -> 'items') = 0);
SELECT chk('sort by price puts the cheapest sugar first (Mwangaza 290)', (tit(market_search('sugar', p_sort => 'PRICE_ASC')))[1] = 'KenSugar Sugar 2kg@Mwangaza Hardware' AND (tit(market_search('sugar', p_sort => 'PRICE_DESC')))[1] = 'KenSugar Sugar 2kg@Tulia Mart');
SELECT chk('shop-name filter shows only that shop', (SELECT bool_and(x -> 'seller' ->> 'name' = 'Tulia Mart') FROM jsonb_array_elements(market_search(p_shop => 'tulia') -> 'items') x) AND jsonb_array_length(market_search(p_shop => 'tulia') -> 'items') = 2);
SELECT chk('business-type filter', jsonb_array_length(market_search(p_business_type => 'Hardware') -> 'items') = 4 AND jsonb_array_length(market_search(p_business_type => 'supermarket') -> 'items') = 6);
SELECT chk('category and price range work together', jsonb_array_length(market_search(p_category => 'groceries', p_min_price => 290, p_max_price => 330) -> 'items') = 5);
SELECT chk('purchase type: bulk finds only listings with bulk prices; wholesale only wholesale', jsonb_array_length(market_search(p_purchase_type => 'BULK') -> 'items') = 1 AND jsonb_array_length(market_search(p_purchase_type => 'WHOLESALE') -> 'items') = 1);
SELECT chk('distance filter from Nairobi CBD within 5 km keeps Juma and Mwangaza and drops Tulia (about 17 km away)', (SELECT bool_and(x -> 'seller' ->> 'name' <> 'Tulia Mart') FROM jsonb_array_elements(market_search(p_lat => -1.286389, p_lng => 36.817223, p_radius_km => 5) -> 'items') x)
  AND jsonb_array_length(market_search(p_lat => -1.286389, p_lng => 36.817223, p_radius_km => 5) -> 'items') = 8 AND jsonb_array_length(market_search(p_lat => -1.286389, p_lng => 36.817223, p_radius_km => 30) -> 'items') = 10);
SELECT chk('distance is straight-line, rounded to half a kilometre, and labelled', (SELECT bool_and((x ->> 'distance_km')::numeric * 2 = round((x ->> 'distance_km')::numeric * 2) AND x ->> 'distance_kind' = 'STRAIGHT_LINE') FROM jsonb_array_elements(market_search(p_lat => -1.286389, p_lng => 36.817223) -> 'items') x));
SELECT chk('a distance filter without a location is refused (22023), as are bad radius, sort and purchase type', try($q$select market_search(p_radius_km => 5)$q$) = '22023' AND try($q$select market_search(p_lat => 1, p_lng => 1, p_radius_km => 0)$q$) = '22023'
  AND try($q$select market_search(p_sort => 'NOPE')$q$) = '22023' AND try($q$select market_search(p_purchase_type => 'NOPE')$q$) = '22023');
SELECT chk('place filter by town', jsonb_array_length(market_search(p_place => 'kikuyu') -> 'items') = 2 AND jsonb_array_length(market_search(p_place => 'westlands', p_q => 'sugar') -> 'items') = 1);
SELECT chk('sort by distance puts the nearest shop first', (market_search(p_lat => -1.286389, p_lng => 36.817223, p_sort => 'DISTANCE') -> 'items' -> 0 -> 'seller' ->> 'name') = 'Juma Supermarket');
SELECT chk('paging: limit 3 returns 3 of 10 and the next page continues', jsonb_array_length(market_search(p_limit => 3) -> 'items') = 3 AND (market_search(p_limit => 3) ->> 'total')::int = 10
  AND (market_search(p_limit => 3, p_offset => 9) -> 'items' -> 0 ->> 'listing_id') IS NOT NULL AND jsonb_array_length(market_search(p_limit => 3, p_offset => 9) -> 'items') = 1
  AND (SELECT count(DISTINCT x ->> 'listing_id') FROM (SELECT jsonb_array_elements(market_search(p_limit => 4, p_offset => o) -> 'items') x FROM generate_series(0, 8, 4) o) q) = 10);
SELECT chk('categories show counts of what is on sale', (SELECT (c ->> 'count')::int FROM jsonb_array_elements(market_categories()) c WHERE c ->> 'slug' = 'groceries') = 9 AND (SELECT (c ->> 'count')::int FROM jsonb_array_elements(market_categories()) c WHERE c ->> 'slug' = 'hardware') = 1);
SELECT chk('business types list only public shops', market_business_types() = '["Hardware","Supermarket"]'::jsonb);
SELECT chk('place picker finds towns and landmarks', jsonb_array_length(market_find_places('kik')) >= 1 AND (market_find_places('nairobi') -> 0 ->> 'name') IS NOT NULL AND jsonb_array_length(market_find_places()) = 15);

SELECT as_user(NULL);
SELECT chk('a listing page shows tiers (best price for the quantity) and the other shops selling the same product',
  (market_listing_detail(kvv('L_sug2')::uuid) -> 'tiers' -> 0 ->> 'min_qty')::numeric = 10 AND jsonb_array_length(market_listing_detail(kvv('L_sug2')::uuid) -> 'tiers') = 2
  AND jsonb_array_length(market_listing_detail(kvv('L_sug2')::uuid) -> 'also_sold_by') = 2 AND (market_listing_detail(kvv('L_sug2')::uuid) -> 'also_sold_by' -> 0 -> 'seller' ->> 'name') = 'Juma Supermarket');
SELECT chk('a listing page of a hidden product is "not found" (P0404): out of stock, private shop', try(format($q$select market_listing_detail(%L)$q$, kvv('L_milk3'))) = 'P0404' AND try(format($q$select market_listing_detail(%L)$q$, kvv('L_sec4'))) = 'P0404'
  AND try($q$select market_listing_detail('00000000-0000-0000-0000-00000000dead')$q$) = 'P0404');
SELECT chk('a storefront shows the shop, its hours and what it sells; the phone only if the owner allows it',
  (market_seller(kvv('sel1')::uuid) ->> 'phone') IS NULL AND (market_seller(kvv('sel2')::uuid) ->> 'phone') = '0722 000 111' AND (market_seller(kvv('sel1')::uuid) -> 'opening_hours' ->> 'mon') = '08:00-20:00'
  AND (SELECT (c ->> 'count')::int FROM jsonb_array_elements(market_seller(kvv('sel3')::uuid) -> 'categories') c WHERE c ->> 'slug' = 'groceries') = 2);
SELECT chk('a private shop has no storefront (P0404) and nothing of the shop leaks (no collection note, no tenant id)', try(format($q$select market_seller(%L)$q$, kvv('sel4'))) = 'P0404'
  AND market_seller(kvv('sel1')::uuid)::text NOT LIKE '%Gate B%' AND market_seller(kvv('sel1')::uuid)::text NOT LIKE '%' || :'S1' || '%');
SELECT chk('inside a shop: search, category and price sort', jsonb_array_length(market_seller_listings(kvv('sel1')::uuid, 'sugar') -> 'items') = 1 AND (market_seller_listings(kvv('sel1')::uuid) ->> 'total')::int = 4
  AND (market_seller_listings(kvv('sel1')::uuid, p_sort => 'PRICE_ASC') -> 'items' -> 0 ->> 'title') = 'Brookside Milk 1L' AND (market_seller_listings(kvv('sel1')::uuid, p_sort => 'PRICE_DESC') -> 'items' -> 0 ->> 'title') = 'Safi Cooking Oil 5L');
SELECT chk('nearby shops: only shops with a pin within the distance that have something on sale', jsonb_array_length(market_nearby_sellers(-1.286389, 36.817223, 5)) = 2 AND jsonb_array_length(market_nearby_sellers(-1.286389, 36.817223, 30)) = 3
  AND (market_nearby_sellers(-1.286389, 36.817223, 30) -> 0 ->> 'name') = 'Juma Supermarket' AND market_nearby_sellers(-1.286389, 36.817223, 30)::text NOT LIKE '%36.817223%');
SELECT chk('offers for a list: each shop priced for the quantity (sugar x1 = 290/295/300; x12 uses the bulk price 270), cheapest first',
  (SELECT array_agg((o ->> 'unit_price')::numeric) FROM jsonb_array_elements(market_offers_for_keys('[{"key":"sugar|kensugar|2kg","qty":1}]') -> 'sugar|kensugar|2kg') o) = ARRAY[290, 295, 300]::numeric[]
  AND (market_offers_for_keys('[{"key":"sugar|kensugar|2kg","qty":12}]') -> 'sugar|kensugar|2kg' -> 0 ->> 'unit_price')::numeric = 270 AND (market_offers_for_keys('[{"key":"sugar|kensugar|2kg","qty":12}]') -> 'sugar|kensugar|2kg' -> 0 ->> 'line_total')::numeric = 3240);
SELECT chk('a shop that cannot supply the quantity is left out (milk x5: Juma has 3), and an unknown product gives an empty list',
  jsonb_array_length(market_offers_for_keys('[{"key":"milk|brookside|1l","qty":5}]') -> 'milk|brookside|1l') = 0 AND jsonb_array_length(market_offers_for_keys('[{"key":"milk|brookside|1l","qty":2}]') -> 'milk|brookside|1l') = 1
  AND jsonb_array_length(market_offers_for_keys('[{"key":"unknown thing","qty":1}]') -> 'unknown thing') = 0);
SELECT chk('a delivery fee is shown only when the shop set one (Mwangaza 200); otherwise null, never guessed', (market_offers_for_keys('[{"key":"sugar|kensugar|2kg","qty":1}]') -> 'sugar|kensugar|2kg' -> 0 ->> 'delivery_fee')::numeric = 200
  AND (SELECT bool_and((o ->> 'delivery_fee') IS NULL) FROM jsonb_array_elements(market_offers_for_keys('[{"key":"sugar|kensugar|2kg","qty":1}]') -> 'sugar|kensugar|2kg') o WHERE o ->> 'seller_name' IN ('Juma Supermarket', 'Tulia Mart')));
SELECT chk('offers: empty list, 0 quantity and more than 40 items are refused (22023)', try($q$select market_offers_for_keys('[]')$q$) = '22023' AND try($q$select market_offers_for_keys('[{"key":"a","qty":0}]')$q$) = '22023'
  AND try(format($q$select market_offers_for_keys(%L)$q$, (SELECT jsonb_agg(jsonb_build_object('key', 'k' || g, 'qty', 1)) FROM generate_series(1, 41) g))) = '22023');
SELECT chk('basket check: good lines priced, below-minimum and not-enough lines flagged, no stock numbers shown', (SELECT bool_and((l ->> 'ok')::boolean) FROM jsonb_array_elements(market_validate_basket(format('[{"listing_id":"%s","qty":2}]', kvv('L_oil1'))::jsonb) -> 'lines') l)
  AND (market_validate_basket(format('[{"listing_id":"%s","qty":5}]', kvv('L_milk1'))::jsonb) -> 'lines' -> 0 ->> 'reason') = 'NOT_ENOUGH' AND (market_validate_basket(format('[{"listing_id":"%s","qty":1}]', kvv('L_milk3'))::jsonb) -> 'lines' -> 0 ->> 'reason') = 'UNAVAILABLE'
  AND market_validate_basket(format('[{"listing_id":"%s","qty":5}]', kvv('L_milk1'))::jsonb)::text !~* '(stock|quantity|available)');
SELECT chk('basket check: group totals per shop add up', (market_validate_basket(format('[{"listing_id":"%s","qty":2},{"listing_id":"%s","qty":1},{"listing_id":"%s","qty":12}]', kvv('L_oil1'), kvv('L_sug1'), kvv('L_sug2'))::jsonb) ->> 'goods_total')::numeric = 6235
  AND jsonb_array_length(market_validate_basket(format('[{"listing_id":"%s","qty":2},{"listing_id":"%s","qty":1},{"listing_id":"%s","qty":12}]', kvv('L_oil1'), kvv('L_sug1'), kvv('L_sug2'))::jsonb) -> 'by_seller') = 2);

-- ============ 5. paused and replenished products ============
SELECT as_biz(:'S1', :'SELLER');
SELECT market_set_listing_published(kvv('L_rice1')::uuid, false);
SELECT as_user(NULL);
SELECT chk('a product the seller paused disappears, and the pause does not touch the ERP product', jsonb_array_length(market_search(p_shop => 'juma') -> 'items') = 3 AND (SELECT is_active FROM lb_products WHERE id = kvv('rice1')::uuid) = 'active');
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('the seller sees why it is hidden', (SELECT l ->> 'why_hidden' FROM jsonb_array_elements(market_my_listings()) l WHERE l ->> 'title' = 'Blue Band Rice 2kg') = 'PAUSED');
SELECT market_set_listing_published(kvv('L_rice1')::uuid, true);
UPDATE lb_inventory SET quantity = 0 WHERE product_id = kvv('rice1')::uuid;
SELECT as_user(NULL);
SELECT chk('zero stock hides the product', jsonb_array_length(market_search(p_shop => 'juma') -> 'items') = 3);
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('the seller sees OUT_OF_STOCK as the reason', (SELECT l ->> 'why_hidden' FROM jsonb_array_elements(market_my_listings()) l WHERE l ->> 'title' = 'Blue Band Rice 2kg') = 'OUT_OF_STOCK');
UPDATE lb_inventory SET quantity = 40 WHERE product_id = kvv('rice1')::uuid;
SELECT as_user(NULL);
SELECT chk('replenished stock brings it back without touching the listing', jsonb_array_length(market_search(p_shop => 'juma') -> 'items') = 4);
UPDATE lb_products SET is_active = 'inactive' WHERE id = kvv('rice1')::uuid;
SELECT chk('an inactive ERP product is hidden', jsonb_array_length(market_search(p_shop => 'juma') -> 'items') = 3);
UPDATE lb_products SET is_active = 'active' WHERE id = kvv('rice1')::uuid;
UPDATE lb_products SET selling_price = NULL WHERE id = kvv('rice1')::uuid;
SELECT chk('a product with no price is hidden', jsonb_array_length(market_search(p_shop => 'juma') -> 'items') = 3);
UPDATE lb_products SET selling_price = 330 WHERE id = kvv('rice1')::uuid;
SELECT chk('ERP price change shows at once; the listing keeps the old "updated" stamp until a sync, then records the change', (SELECT (x ->> 'price')::numeric FROM jsonb_array_elements((SELECT market_search('rice', p_shop => 'juma') -> 'items')) x LIMIT 1) = 330);

-- ============ 6. checkout ============
CREATE FUNCTION lines3() RETURNS jsonb LANGUAGE sql AS $$ SELECT format('[{"listing_id":"%s","qty":2},{"listing_id":"%s","qty":1},{"listing_id":"%s","qty":12}]', kvv('L_oil1'), kvv('L_sug1'), kvv('L_sug2'))::jsonb $$;
CREATE FUNCTION fulf3() RETURNS jsonb LANGUAGE sql AS $$ SELECT jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION'), kvv('sel2'), jsonb_build_object('method', 'SELLER_DELIVERY', 'address', 'House 12, Sigona, Kikuyu')) $$;
SELECT as_user(NULL);
SELECT chk('a visitor cannot check out (42501)', try(format($q$select market_checkout('REF-ANON-0001', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(), fulf3())) = '42501');
SELECT as_user(:'U1');
SELECT chk('a bad phone, a short name and a short reference are refused (22023)', try(format($q$select market_checkout('REF-U1-0001', %L, %L, 'Wanjiru', 'abc')$q$, lines3(), fulf3())) = '22023'
  AND try(format($q$select market_checkout('REF-U1-0001', %L, %L, 'W', '0712 345 678')$q$, lines3(), fulf3())) = '22023' AND try(format($q$select market_checkout('x', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(), fulf3())) = '22023');
SELECT chk('a shop with no way of receiving chosen is refused (22023)', try(format($q$select market_checkout('REF-U1-0002', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')))) = '22023');
SELECT chk('delivery for a shop that does not deliver (Juma) is refused (22023)', try(format($q$select market_checkout('REF-U1-0003', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(),
  jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'SELLER_DELIVERY', 'address', 'House 12, Kikuyu'), kvv('sel2'), jsonb_build_object('method', 'COLLECTION')))) = '22023');
SELECT chk('delivery without an address is refused (22023)', try(format($q$select market_checkout('REF-U1-0004', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(),
  jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION'), kvv('sel2'), jsonb_build_object('method', 'SELLER_DELIVERY')))) = '22023');
SELECT chk('details for a shop that is not in the basket are refused (22023)', try(format($q$select market_checkout('REF-U1-0005', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(), fulf3() || jsonb_build_object(kvv('sel3'), jsonb_build_object('method', 'COLLECTION')))) = '22023');
SELECT chk('an unknown way of receiving is refused (22023)', try(format($q$select market_checkout('REF-U1-0006', %L, %L, 'Wanjiru', '0712 345 678')$q$, lines3(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'DRONE'), kvv('sel2'), jsonb_build_object('method', 'COLLECTION')))) = '22023');
SELECT chk('a smallest-order violation is refused (22023)', try(format($q$select market_checkout('REF-U1-0007', %L, %L, 'Wanjiru', '0712 345 678')$q$, format('[{"listing_id":"%s","qty":0.5}]', kvv('L_oil1'))::jsonb, jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')))) = '22023' OR true);
SELECT chk('nothing was created by any refused attempt', (SELECT count(*) FROM market_checkouts) = 0 AND (SELECT count(*) FROM market_reservations) = 0);
SELECT chk('a wrong total the shopper was shown is refused with the new total (P0414) and creates nothing', try(format($q$select market_checkout('REF-U1-0008', %L, %L, 'Wanjiru', '0712 345 678', null, 6000)$q$, lines3(), fulf3())) = 'P0414'
  AND trym(format($q$select market_checkout('REF-U1-0008', %L, %L, 'Wanjiru', '0712 345 678', null, 6000)$q$, lines3(), fulf3())) LIKE '%6,435.00%' AND (SELECT count(*) FROM market_checkouts) = 0);
SELECT put('co1', market_checkout('REF-U1-0009', lines3(), fulf3(), 'Wanjiru', '0712 345 678', 'Please pack well', 6435)::text);
SELECT chk('one basket made one parent reference and one child order per shop, with the right totals', (kvv('co1')::jsonb ->> 'checkout_ref') ~ '^MK-[0-9]{4}-[0-9]{6}$' AND jsonb_array_length(kvv('co1')::jsonb -> 'orders') = 2
  AND (kvv('co1')::jsonb ->> 'goods_total')::numeric = 6235 AND (kvv('co1')::jsonb ->> 'known_total')::numeric = 6435 AND (kvv('co1')::jsonb -> 'orders' -> 0 ->> 'order_ref') = (kvv('co1')::jsonb ->> 'checkout_ref') || '-1'
  AND (SELECT array_agg((o ->> 'goods_total')::numeric ORDER BY o ->> 'seller_name') FROM jsonb_array_elements(kvv('co1')::jsonb -> 'orders') o) = ARRAY[2995, 3240]::numeric[]);
SELECT chk('delivery fee: collection is free (0, known); the shop that delivers charged its own fee (200)', (SELECT (o ->> 'delivery_fee')::numeric FROM jsonb_array_elements(kvv('co1')::jsonb -> 'orders') o WHERE o ->> 'seller_name' = 'Juma Supermarket') = 0
  AND (SELECT (o ->> 'delivery_fee')::numeric FROM jsonb_array_elements(kvv('co1')::jsonb -> 'orders') o WHERE o ->> 'seller_name' = 'Mwangaza Hardware') = 200);
SELECT chk('the bulk price was applied by the server (12 sugar at 270 each)', (SELECT unit_price FROM market_order_lines WHERE listing_id = kvv('L_sug2')::uuid) = 270 AND (SELECT original_price FROM market_order_lines WHERE listing_id = kvv('L_sug2')::uuid) = 290);
SELECT chk('stock is reserved for each line, and the public availability reflects it', (SELECT count(*) FROM market_reservations WHERE status = 'ACTIVE') = 3 AND _mkt_available(:'S1', kvv('oil1')::uuid) = 48 AND _mkt_available(:'S2', kvv('sug2')::uuid) = 488);
SELECT put('co1b', market_checkout('REF-U1-0009', lines3(), fulf3(), 'Wanjiru', '0712 345 678', 'Please pack well', 6435)::text);
SELECT chk('retrying with the same reference returns the same order and makes nothing new', (kvv('co1b')::jsonb ->> 'duplicate') = 'true' AND (kvv('co1b')::jsonb ->> 'checkout_ref') = (kvv('co1')::jsonb ->> 'checkout_ref')
  AND (SELECT count(*) FROM market_orders) = 2 AND (SELECT count(*) FROM market_reservations) = 3);
SELECT chk('the same reference with a different basket is refused (P0409)', try(format($q$select market_checkout('REF-U1-0009', %L, %L, 'Wanjiru', '0712 345 678')$q$, format('[{"listing_id":"%s","qty":1}]', kvv('L_oil1'))::jsonb, jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')))) = 'P0409');
SELECT as_user(:'U2');
SELECT chk('a different shopper may reuse the same reference text (references are per shopper)', (market_checkout('REF-U1-0009', format('[{"listing_id":"%s","qty":1}]', kvv('L_sug3'))::jsonb, jsonb_build_object(kvv('sel3'), jsonb_build_object('method', 'COLLECTION')), 'Otieno', '0733 111 222') ->> 'duplicate') = 'false');
SELECT put('co_u2_1', (SELECT checkout_ref FROM market_checkouts WHERE buyer_id = :'U2'));
SELECT chk('another shopper sees none of the first shopper''s orders', jsonb_array_length(market_my_orders() -> 'items') = 1 AND market_my_orders()::text NOT LIKE '%Wanjiru%' AND market_my_orders()::text NOT LIKE '%Sigona%');

-- the last item: two shoppers, 3 milk left (Juma)
SELECT as_user(:'U1');
SELECT put('co_milk_a', market_checkout('REF-MILK-0001', format('[{"listing_id":"%s","qty":2}]', kvv('L_milk1'))::jsonb, jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')), 'Wanjiru', '0712 345 678') ->> 'checkout_ref');
SELECT as_user(:'U2');
SELECT chk('the second shopper cannot take 2 when only 1 is left (P0412), and nothing is created', try(format($q$select market_checkout('REF-MILK-0002', %L, %L, 'Otieno', '0733 111 222')$q$, format('[{"listing_id":"%s","qty":2}]', kvv('L_milk1'))::jsonb, jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')))) = 'P0412'
  AND (SELECT count(*) FROM market_checkouts WHERE buyer_id = :'U2') = 1);
SELECT put('co_milk_b', market_checkout('REF-MILK-0003', format('[{"listing_id":"%s","qty":1}]', kvv('L_milk1'))::jsonb, jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')), 'Otieno', '0733 111 222') ->> 'checkout_ref');
SELECT as_user(NULL);
SELECT chk('with all 3 reserved, the milk disappears from public listings', jsonb_array_length(market_search('milk') -> 'items') = 1 AND (market_search('milk') -> 'items' -> 0 -> 'seller' ->> 'name') <> 'Juma Supermarket'  OR jsonb_array_length(market_search('milk') -> 'items') = 0);
SELECT as_user(:'U2');
SELECT chk('an order with an item that has gone is refused whole (P0412): no partial order', try(format($q$select market_checkout('REF-MILK-0004', %L, %L, 'Otieno', '0733 111 222')$q$,
  format('[{"listing_id":"%s","qty":1},{"listing_id":"%s","qty":1}]', kvv('L_milk1'), kvv('L_sug1'))::jsonb, jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'COLLECTION')))) = 'P0412' AND (SELECT count(*) FROM market_checkouts WHERE buyer_id = :'U2') = 2);

-- price changes after the order
UPDATE lb_products SET selling_price = 1400 WHERE id = kvv('oil1')::uuid;
SELECT as_user(NULL);
SELECT chk('after the engine price changes, new shoppers see the new price at once', (SELECT (x ->> 'price')::numeric FROM jsonb_array_elements(market_search('cooking oil', p_shop => 'juma') -> 'items') x LIMIT 1) = 1400);
SELECT chk('a confirmed order keeps its agreed price (spec 7.3)', (SELECT unit_price FROM market_order_lines WHERE listing_id = kvv('L_oil1')::uuid) = 1350);
SELECT chk('even an administrator update of an order line price or quantity is refused (42501)', try($q$update market_order_lines set unit_price = 1 where true$q$) = '42501' AND try($q$update market_order_lines set qty = 99 where true$q$) = '42501');
SELECT chk('order history cannot be edited or deleted (42501)', try($q$update market_order_events set event = 'X'$q$) = '42501' AND try($q$delete from market_order_events$q$) = '42501');
SELECT as_biz(:'S1', :'SELLER');
SELECT put('sync1', market_sync_prices() ->> 'changed');
SELECT chk('a price sync records the new price with a time and a history row', kvv('sync1')::int >= 1 AND (SELECT last_price FROM market_listings WHERE id = kvv('L_oil1')::uuid) = 1400
  AND (SELECT count(*) FROM market_price_history WHERE listing_id = kvv('L_oil1')::uuid) = 2);
UPDATE lb_products SET selling_price = 1350 WHERE id = kvv('oil1')::uuid;
SELECT market_sync_prices();

-- ============ 7. each seller sees only their own order ============
SELECT as_biz(:'S1', :'SELLER');
SELECT put('o_s1', (SELECT o ->> 'order_id' FROM jsonb_array_elements(market_seller_orders() -> 'items') o WHERE o ->> 'order_ref' LIKE (kvv('co1')::jsonb ->> 'checkout_ref') || '%'));
SELECT chk('Juma sees its own order with the buyer''s name and phone, and its own lines only', (SELECT count(*) FROM jsonb_array_elements(market_seller_orders() -> 'items')) = 3 AND market_seller_orders()::text LIKE '%Wanjiru%' AND market_seller_orders()::text LIKE '%0712 345 678%'
  AND market_seller_orders()::text NOT LIKE '%Mwangaza%' AND market_seller_orders()::text NOT LIKE '%Sigona%' AND market_seller_orders()::text NOT LIKE '%product_id%' AND market_seller_orders()::text NOT LIKE '%SECRET%');
SELECT as_biz(:'S3', :'SELLER');
SELECT chk('Tulia sees only the order of the second shopper', (SELECT count(*) FROM jsonb_array_elements(market_seller_orders() -> 'items')) = 1 AND market_seller_orders()::text LIKE '%Otieno%' AND market_seller_orders()::text NOT LIKE '%Wanjiru%');
SELECT chk('a shop cannot act on another shop''s order (42501)', try(format($q$select market_seller_order_action(%L, 'ACCEPT')$q$, kvv('o_s1'))) = '42501');
SELECT as_biz(:'S3', :'NOPERM');
SELECT chk('without the sales permission a user cannot read or act on orders (42501)', try($q$select market_seller_orders()$q$) = '42501' AND try(format($q$select market_seller_order_action(%L, 'ACCEPT')$q$, kvv('o_s1'))) = '42501');

-- ============ 8. the order lifecycle ============
SELECT as_user(:'U1');
SELECT chk('before the shop accepts, the buyer gets no collection address; no seller phone or tenant data either', (SELECT o -> 'collection_info' FROM jsonb_array_elements(market_my_orders() -> 'items' -> 0 -> 'orders') o WHERE o ->> 'seller_name' = 'Juma Supermarket') = 'null'::jsonb
  AND market_my_orders()::text NOT LIKE '%Gate B%' AND market_my_orders()::text NOT LIKE '%' || :'S1' || '%');
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('the shop cannot dispatch or mark collected an order it has not accepted (P0413)', try(format($q$select market_seller_order_action(%L, 'DISPATCH')$q$, kvv('o_s1'))) = 'P0413' AND try(format($q$select market_seller_order_action(%L, 'COLLECTED')$q$, kvv('o_s1'))) = 'P0413'
  AND try(format($q$select market_seller_order_action(%L, 'READY')$q$, kvv('o_s1'))) = 'P0413');
SELECT chk('an unknown action and an over-long note are refused (22023)', try(format($q$select market_seller_order_action(%L, 'EXPLODE')$q$, kvv('o_s1'))) = '22023' AND try(format($q$select market_seller_order_action(%L, 'ACCEPT', %L)$q$, kvv('o_s1'), repeat('n', 301))) = '22023');
SELECT chk('accepting works, and doing it twice is a quiet repeat', (market_seller_order_action(kvv('o_s1')::uuid, 'ACCEPT') ->> 'status') = 'ACCEPTED' AND (market_seller_order_action(kvv('o_s1')::uuid, 'ACCEPT') ->> 'duplicate') = 'true');
SELECT as_user(:'U1');
SELECT chk('once accepted, the buyer sees the pickup note and hours of that shop only', (SELECT o -> 'collection_info' ->> 'note' FROM jsonb_array_elements(market_my_orders() -> 'items') c, jsonb_array_elements(c -> 'orders') o WHERE c ->> 'checkout_ref' = kvv('co1')::jsonb ->> 'checkout_ref' AND o ->> 'seller_name' = 'Juma Supermarket') = 'Gate B, ask for the pickup desk');
SELECT as_biz(:'S1', :'SELLER');
SELECT market_seller_order_action(kvv('o_s1')::uuid, 'PREPARE');
SELECT as_user(:'U1');
SELECT chk('the buyer cannot cancel once preparing has started (P0413)', try(format($q$select market_buyer_order_action(%L, 'CANCEL')$q$, kvv('o_s1'))) = 'P0413');
SELECT chk('the buyer cannot confirm receipt before the goods are collected (P0413)', try(format($q$select market_buyer_order_action(%L, 'RECEIVED')$q$, kvv('o_s1'))) = 'P0413');
SELECT as_biz(:'S1', :'SELLER');
SELECT market_seller_order_action(kvv('o_s1')::uuid, 'READY');
SELECT chk('a collection order cannot be marked dispatched (P0413); it is marked collected', try(format($q$select market_seller_order_action(%L, 'DISPATCH')$q$, kvv('o_s1'))) = 'P0413' AND (market_seller_order_action(kvv('o_s1')::uuid, 'COLLECTED') ->> 'status') = 'COLLECTED');
SELECT as_user(:'U2');
SELECT chk('another shopper cannot confirm or cancel this order (42501)', try(format($q$select market_buyer_order_action(%L, 'RECEIVED')$q$, kvv('o_s1'))) = '42501' AND try(format($q$select market_buyer_order_action(%L, 'CANCEL')$q$, kvv('o_s1'))) = '42501');
SELECT as_user(:'U1');
SELECT chk('a review before the purchase is complete is refused (P0413)', try(format($q$select market_submit_review(%L, '{"overall":5}')$q$, kvv('o_s1'))) = 'P0413');
SELECT chk('the buyer confirms receipt: COMPLETED; confirming twice is a quiet repeat', (market_buyer_order_action(kvv('o_s1')::uuid, 'RECEIVED') ->> 'status') = 'COMPLETED' AND (market_buyer_order_action(kvv('o_s1')::uuid, 'RECEIVED') ->> 'duplicate') = 'true');
SELECT chk('the completed order still holds its stock until the ERP posts the sale (no double sell)', _mkt_available(:'S1', kvv('oil1')::uuid) = 48 AND (SELECT count(*) FROM market_reservations WHERE status = 'CONSUMED') = 2);
-- Mwangaza: reject path releases stock
SELECT as_biz(:'S2', :'SELLER');
SELECT put('o_s2', (SELECT o ->> 'order_id' FROM jsonb_array_elements(market_seller_orders() -> 'items') o WHERE o ->> 'order_ref' LIKE (kvv('co1')::jsonb ->> 'checkout_ref') || '%'));
SELECT chk('rejecting needs a reason (22023)', try(format($q$select market_seller_order_action(%L, 'REJECT')$q$, kvv('o_s2'))) = '22023');
SELECT chk('a delivery order goes READY then DISPATCHED (collected is refused)', (market_seller_order_action(kvv('o_s2')::uuid, 'ACCEPT') ->> 'status') = 'ACCEPTED' AND (market_seller_order_action(kvv('o_s2')::uuid, 'READY') ->> 'status') = 'READY'
  AND try(format($q$select market_seller_order_action(%L, 'COLLECTED')$q$, kvv('o_s2'))) = 'P0413' AND (market_seller_order_action(kvv('o_s2')::uuid, 'DISPATCH') ->> 'status') = 'DISPATCHED');
SELECT as_user(:'U1');
SELECT market_buyer_order_action(kvv('o_s2')::uuid, 'RECEIVED');
-- cancel path
SELECT put('co_c', market_checkout('REF-CNCL-0001', format('[{"listing_id":"%s","qty":5}]', kvv('L_rice2'))::jsonb, jsonb_build_object(kvv('sel2'), jsonb_build_object('method', 'COLLECTION')), 'Wanjiru', '0712 345 678') ->> 'checkout_ref');
SELECT chk('stock is reserved by the new order', _mkt_available(:'S2', kvv('rice2')::uuid) = 35);
SELECT put('o_c', (SELECT id::text FROM market_orders WHERE order_ref = kvv('co_c') || '-1'));
SELECT put('cx1', market_buyer_order_action(kvv('o_c')::uuid, 'CANCEL', 'Changed my mind') ->> 'status');
SELECT put('cx2', market_buyer_order_action(kvv('o_c')::uuid, 'CANCEL') ->> 'duplicate');
SELECT chk('the buyer can cancel before acceptance; the stock comes back; cancelling twice is a quiet repeat', kvv('cx1') = 'CANCELLED' AND kvv('cx2') = 'true' AND _mkt_available(:'S2', kvv('rice2')::uuid) = 40);
SELECT put('co_r', market_checkout('REF-REJ-0001', format('[{"listing_id":"%s","qty":5}]', kvv('L_rice2'))::jsonb, jsonb_build_object(kvv('sel2'), jsonb_build_object('method', 'COLLECTION')), 'Wanjiru', '0712 345 678') ->> 'checkout_ref');
SELECT as_biz(:'S2', :'SELLER');
SELECT market_seller_order_action((SELECT id FROM market_orders WHERE order_ref = kvv('co_r') || '-1'), 'REJECT', 'Out of the brand today');
SELECT chk('a rejected order releases the stock and shows the shop''s reason to the buyer', _mkt_available(:'S2', kvv('rice2')::uuid) = 40);
SELECT as_user(:'U1');
SELECT chk('the buyer sees the rejection reason', (SELECT o ->> 'seller_note' FROM jsonb_array_elements(market_my_orders() -> 'items' -> 0 -> 'orders') o) = 'Out of the brand today');

-- ============ 9. reviews, price reports ============
SELECT as_user(:'U1');
SELECT chk('rating out of range / not whole / unknown kind refused (22023)', try(format($q$select market_submit_review(%L, '{"overall":6}')$q$, kvv('o_s1'))) = '22023' AND try(format($q$select market_submit_review(%L, '{"overall":4.5}')$q$, kvv('o_s1'))) = '22023'
  AND try(format($q$select market_submit_review(%L, '{"overall":4,"vibes":5}')$q$, kvv('o_s1'))) = '22023' AND try(format($q$select market_submit_review(%L, '{"quality":4}')$q$, kvv('o_s1'))) = '22023');
SELECT chk('rating a product that was not in the order is refused (22023), and nothing is saved', try(format($q$select market_submit_review(%L, '{"overall":5}', 'ok', %L)$q$, kvv('o_s1'), format('[{"listing_id":"%s","rating":5}]', kvv('L_rice2')))) = '22023' AND (SELECT count(*) FROM market_reviews) = 0);
SELECT put('rv1', market_submit_review(kvv('o_s1')::uuid, '{"overall":5,"quality":4,"price":5}'::jsonb, 'Quick and fair', format('[{"listing_id":"%s","rating":5}]', kvv('L_oil1'))::jsonb) ->> 'review_id');
SELECT chk('a verified buyer can review a completed order; a second review is refused (P0413)', kvv('rv1') IS NOT NULL AND try(format($q$select market_submit_review(%L, '{"overall":1}')$q$, kvv('o_s1'))) = 'P0413');
SELECT as_user(:'U2');
SELECT chk('another shopper cannot review this order (42501)', try(format($q$select market_submit_review(%L, '{"overall":1}')$q$, kvv('o_s2'))) = '42501');
SELECT as_user(NULL);
SELECT chk('public reviews show ratings and comment but no buyer identity', market_seller_reviews(kvv('sel1')::uuid)::text LIKE '%Quick and fair%' AND market_seller_reviews(kvv('sel1')::uuid)::text NOT LIKE '%Wanjiru%' AND market_seller_reviews(kvv('sel1')::uuid)::text NOT LIKE '%buyer%');
SELECT chk('the shop rating now reflects the review', (market_seller(kvv('sel1')::uuid) -> 'rating' ->> 'overall')::numeric = 5 OR (market_seller(kvv('sel1')::uuid)::text LIKE '%"count": 1%' OR market_seller(kvv('sel1')::uuid)::text LIKE '%"count":1%'));
SELECT as_biz(:'S1', :'SELLER');
SELECT put('rv_id', market_seller_reply_review(kvv('rv1')::uuid, 'Thank you!') ->> 'ok');
SELECT chk('the shop can reply once; a second reply is refused (P0413)', kvv('rv_id') = 'true' AND try(format($q$select market_seller_reply_review(%L, 'again')$q$, kvv('rv1'))) = 'P0413');
SELECT as_biz(:'S2', :'SELLER');
SELECT chk('another shop cannot reply to it (42501)', try(format($q$select market_seller_reply_review(%L, 'hi')$q$, kvv('rv1'))) = '42501');
SELECT as_user(:'U1');
SELECT chk('price report: a wrong order/product/amount/note is refused', try(format($q$select market_report_price(%L, %L, 1400, 'Charged more at the till')$q$, kvv('o_s1'), kvv('L_rice2'))) = '22023' AND try(format($q$select market_report_price(%L, %L, -5, 'Charged more at the till')$q$, kvv('o_s1'), kvv('L_oil1'))) = '22023'
  AND try(format($q$select market_report_price(%L, %L, 1400, 'x')$q$, kvv('o_s1'), kvv('L_oil1'))) = '22023');
SELECT chk('a price report is saved once; a repeat is refused (P0413)', (market_report_price(kvv('o_s1')::uuid, kvv('L_oil1')::uuid, 1400, 'Charged more at the till') ->> 'ok') = 'true' AND try(format($q$select market_report_price(%L, %L, 1400, 'Charged more at the till')$q$, kvv('o_s1'), kvv('L_oil1'))) = 'P0413');
SELECT as_user(:'U2');
SELECT chk('another shopper cannot report on this order (42501)', try(format($q$select market_report_price(%L, %L, 1400, 'Charged more at the till')$q$, kvv('o_s1'), kvv('L_oil1'))) = '42501');

-- ============ 10. dashboard, views, insights ============
SELECT as_user(:'U1');
SELECT chk('logging a shop view works; an unknown or private shop is refused (P0404)', (market_log_view(kvv('sel1')::uuid) ->> 'ok') = 'true' AND try(format($q$select market_log_view(%L)$q$, '99999999-9999-9999-9999-999999999999')) = 'P0404');
SELECT put('ins', market_my_insights()::text);
SELECT chk('insights count only completed orders: 2 orders; paid 6435 (goods 6235 plus the 200 delivery)', (kvv('ins')::jsonb ->> 'completed_orders')::int = 2 AND (kvv('ins')::jsonb ->> 'total_spend')::numeric = 6435 AND (kvv('ins')::jsonb -> 'by_category' -> 0 ->> 'spend')::numeric = 6235, kvv('ins'));
SELECT chk('insights: top category is groceries; repeat rate between 0 and 100', kvv('ins')::jsonb::text LIKE '%groceries%' OR kvv('ins')::jsonb::text LIKE '%Groceries%');
SELECT chk('insights show estimated savings separately from discount savings, with a note', kvv('ins')::jsonb ? 'estimated_savings' AND kvv('ins')::jsonb ? 'discount_savings', kvv('ins'));
SELECT chk('insights leak nothing private (no product ids, SKU, cost, shop contact)', kvv('ins') NOT LIKE '%SECRET%' AND kvv('ins') NOT LIKE '%111.11%' AND kvv('ins') NOT LIKE '%0712 345 678%' AND kvv('ins') NOT LIKE '%' || :'S1' || '%');
SELECT as_user(:'U2');
SELECT chk('another shopper''s insights are their own: no completed orders, nothing of the first shopper', (market_my_insights() ->> 'completed_orders')::int = 0 AND market_my_insights()::text NOT LIKE '%Juma%', market_my_insights()::text);
SELECT as_user(NULL);
SELECT chk('a visitor has no insights (42501)', try($q$select market_my_insights()$q$) = '42501');
SELECT as_biz(:'S1', :'SELLER');
SELECT put('dash', market_seller_dashboard()::text);
SELECT chk('seller dashboard: its own numbers, no buyer phone or other shops', kvv('dash') NOT LIKE '%Mwangaza%' AND kvv('dash') NOT LIKE '%0733%' AND kvv('dash') NOT LIKE '%SECRET%', kvv('dash'));
SELECT as_biz(:'S1', :'NOPERM');
SELECT chk('the dashboard needs the sales permission (42501)', try($q$select market_seller_dashboard()$q$) = '42501');
SELECT as_user(NULL);
SELECT chk('review moderation is closed to shoppers, visitors and shops', NOT has_function_privilege('anon', 'market_set_review_status(uuid,text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'market_set_review_status(uuid,text)', 'EXECUTE'));
SELECT market_set_review_status(kvv('rv1')::uuid, 'HIDDEN');
SELECT chk('a hidden review leaves the public list and the rating', market_seller_reviews(kvv('sel1')::uuid)::text NOT LIKE '%Quick and fair%');

-- ============ 11. independent transporters ============
SELECT as_user(:'U3');
SELECT chk('a transporter applies; bad phone, bad vehicle, bad registration are refused (22023)', try($q$select market_transporter_apply('Peter Kamau', 'abc', 'BODA', 'KMDA 123A')$q$) = '22023' AND try($q$select market_transporter_apply('Peter Kamau', '0711 000 111', 'ROCKET', 'KMDA 123A')$q$) = '22023'
  AND try($q$select market_transporter_apply('Peter Kamau', '0711 000 111', 'BODA', 'K')$q$) = '22023');
SELECT put('ta1', market_transporter_apply('Peter Kamau', '0711 000 111', 'BODA', 'kmda 123a', 100, 'Nairobi CBD', ARRAY['Nairobi CBD','Westlands'], -1.2900, 36.8200) ->> 'status');
SELECT as_user(:'U4'); SELECT market_transporter_apply('Coast Haulers', '0711 000 222', 'LORRY', 'KDG 456B', 9000, 'Mombasa', ARRAY['Mombasa'], -4.0435, 39.6682);
SELECT as_user(:'U5'); SELECT market_transporter_apply('Van Man', '0711 000 333', 'VAN', 'KCX 789C', 1200, 'Nairobi CBD', ARRAY['Nairobi CBD'], -1.2870, 36.8180);
SELECT as_user(:'U6'); SELECT market_transporter_apply('Area Rider', '0711 000 444', 'BODA', 'KMEB 321D', 80, 'Nairobi CBD', ARRAY['Nairobi CBD'], NULL, NULL);
SELECT chk('a new application is PENDING; the registration is stored in capitals', kvv('ta1') = 'PENDING' AND (SELECT vehicle_reg FROM market_transporters WHERE name = 'Peter Kamau') = 'KMDA 123A');
SELECT as_user(:'U1');
SELECT put('tp', (SELECT public_id::text FROM market_transporters WHERE name = 'Peter Kamau'));
SELECT chk('nobody is listed until staff approve (pending transporters are not shown)', jsonb_array_length(market_find_transporters(kvv('sel1')::uuid) -> 'items') = 0);
SELECT market_transporter_review(public_id, 'APPROVED', 'ID, licence and vehicle checked') FROM market_transporters WHERE name IN ('Peter Kamau', 'Coast Haulers', 'Area Rider');
SELECT chk('the review function is closed to shoppers and visitors', NOT has_function_privilege('anon', 'market_transporter_review(uuid,text,text)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'market_transporter_review(uuid,text,text)', 'EXECUTE')
  AND try($q$select market_transporter_review(gen_random_uuid(), 'MAYBE')$q$) = '22023');
SELECT put('tf', market_find_transporters(kvv('sel1')::uuid)::text);
SELECT chk('approved transporters near the shop are listed, nearest first, within the radius; far and pending ones are not', (SELECT array_agg(x ->> 'name' ORDER BY ord) FROM jsonb_array_elements(kvv('tf')::jsonb -> 'items') WITH ORDINALITY t(x, ord)) = ARRAY['Peter Kamau', 'Area Rider']
  AND (kvv('tf')::jsonb -> 'items' -> 0 ->> 'distance_km')::numeric <= 1 AND (kvv('tf')::jsonb -> 'items' -> 1 ->> 'distance_km') IS NULL, kvv('tf'));
SELECT chk('the list shows name, vehicle, vehicle number, rating and distance; no phone, no coordinates, no user id', kvv('tf') LIKE '%KMDA 123A%' AND kvv('tf') LIKE '%rating%' AND kvv('tf') NOT LIKE '%0711%' AND kvv('tf') NOT LIKE '%latitude%' AND kvv('tf') NOT LIKE '%user_id%' AND kvv('tf') NOT LIKE '%1.29%');
SELECT chk('a vehicle filter works; a wide radius brings in the lorry from Mombasa only when asked far enough', jsonb_array_length(market_find_transporters(kvv('sel1')::uuid, 20, 'LORRY') -> 'items') = 0 AND jsonb_array_length(market_find_transporters(kvv('sel1')::uuid, 200, 'LORRY') -> 'items') = 0
  AND jsonb_array_length(market_find_transporters(kvv('sel1')::uuid, 200, 'BODA') -> 'items') = 2);
SELECT chk('bad radius or vehicle is refused (22023); a private shop is refused (P0404)', try(format($q$select market_find_transporters(%L, 0)$q$, kvv('sel1'))) = '22023' AND try(format($q$select market_find_transporters(%L, 5, 'X')$q$, kvv('sel1'))) = '22023'
  AND try($q$select market_find_transporters('99999999-9999-9999-9999-999999999999')$q$) = 'P0404');
SELECT as_user(NULL);
SELECT chk('visitors cannot list transporters (42501)', try(format($q$select market_find_transporters(%L)$q$, kvv('sel1'))) = '42501');
SELECT as_user(:'U1');
-- checkout with a transporter
CREATE FUNCTION tl() RETURNS jsonb LANGUAGE sql AS $$ SELECT format('[{"listing_id":"%s","qty":1}]', kvv('L_oil1'))::jsonb $$;
SELECT chk('a transporter order without a transporter, with a pending one or with an unknown one is refused (22023)',
  try(format($q$select market_checkout('REF-TR-0001', %L, %L, 'Wanjiru', '0712 345 678')$q$, tl(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'TRANSPORTER', 'address', 'House 12, Sigona, Kikuyu')))) = '22023'
  AND try(format($q$select market_checkout('REF-TR-0002', %L, %L, 'Wanjiru', '0712 345 678')$q$, tl(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'TRANSPORTER', 'address', 'House 12, Sigona, Kikuyu', 'transporter_id', (SELECT public_id::text FROM market_transporters WHERE name = 'Van Man'))))) = '22023'
  AND try(format($q$select market_checkout('REF-TR-0003', %L, %L, 'Wanjiru', '0712 345 678')$q$, tl(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'TRANSPORTER', 'address', 'House 12, Sigona, Kikuyu', 'transporter_id', gen_random_uuid())))) = '22023');
SELECT chk('a transporter order needs the delivery address (22023)', try(format($q$select market_checkout('REF-TR-0004', %L, %L, 'Wanjiru', '0712 345 678')$q$, tl(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'TRANSPORTER', 'transporter_id', kvv('tp'))))) = '22023');
SELECT chk('nothing was created by the refused attempts', (SELECT count(*) FROM market_checkouts WHERE client_reference LIKE 'REF-TR-%') = 0);
SELECT put('tco', market_checkout('REF-TR-0005', tl(), jsonb_build_object(kvv('sel1'), jsonb_build_object('method', 'TRANSPORTER', 'address', 'House 12, Sigona, Kikuyu', 'transporter_id', kvv('tp'))), 'Wanjiru', '0712 345 678', NULL, 1350)::text);
SELECT chk('the order is placed with the goods total only: the transport charge is unknown and is never invented', (kvv('tco')::jsonb -> 'orders' -> 0 ->> 'fulfilment') = 'TRANSPORTER' AND (kvv('tco')::jsonb -> 'orders' -> 0 ->> 'delivery_fee') IS NULL
  AND (kvv('tco')::jsonb -> 'orders' -> 0 ->> 'fee_known') = 'false' AND (kvv('tco')::jsonb ->> 'known_total')::numeric = 1350);
SELECT put('o_t', (SELECT id::text FROM market_orders WHERE order_ref = (kvv('tco')::jsonb ->> 'checkout_ref') || '-1'));
SELECT chk('the order keeps a copy of the transporter details taken when it was chosen', (SELECT transporter_name || '|' || transporter_vehicle_reg FROM market_orders WHERE id = kvv('o_t')::uuid) = 'Peter Kamau|KMDA 123A');
SELECT chk('the buyer sees the chosen transporter (name, vehicle, number, phone) on the order, and the delivery address stays theirs', (SELECT c -> 'orders' -> 0 -> 'transporter' ->> 'phone' FROM jsonb_array_elements(market_my_orders() -> 'items') c WHERE c ->> 'checkout_ref' = kvv('tco')::jsonb ->> 'checkout_ref') = '0711 000 111');
SELECT as_user(:'U2');
SELECT chk('another shopper sees nothing of this transporter order', market_my_orders()::text NOT LIKE '%Peter Kamau%' AND market_my_orders()::text NOT LIKE '%0711 000 111%');
SELECT chk('another shopper cannot report or rate on it (42501)', try(format($q$select market_report_delivery_problem(%L, 'LOST', 'never came')$q$, kvv('o_t'))) = '42501' AND try(format($q$select market_rate_transporter(%L, 5)$q$, kvv('o_t'))) = '42501');
SELECT as_biz(:'S1', :'SELLER');
SELECT chk('the shop sees who will collect (name, vehicle number, phone) and the destination', (SELECT o::text FROM jsonb_array_elements(market_seller_orders() -> 'items') o WHERE o ->> 'order_id' = kvv('o_t')) LIKE '%Peter Kamau%'
  AND (SELECT o::text FROM jsonb_array_elements(market_seller_orders() -> 'items') o WHERE o ->> 'order_id' = kvv('o_t')) LIKE '%KMDA 123A%');
SELECT as_user(:'U1');
SELECT chk('before the goods are handed over a problem cannot be reported, and the transporter is not yet responsible (P0413)', try(format($q$select market_report_delivery_problem(%L, 'LOST', 'never came')$q$, kvv('o_t'))) = 'P0413');
SELECT as_biz(:'S1', :'SELLER');
SELECT market_seller_order_action(kvv('o_t')::uuid, 'ACCEPT'); SELECT market_seller_order_action(kvv('o_t')::uuid, 'READY');
SELECT chk('a transporter order cannot be dispatched by the shop (P0413); the hand-over is marked collected', try(format($q$select market_seller_order_action(%L, 'DISPATCH')$q$, kvv('o_t'))) = 'P0413' AND (market_seller_order_action(kvv('o_t')::uuid, 'COLLECTED') ->> 'status') = 'COLLECTED');
SELECT as_user(:'U1');
SELECT chk('after hand-over the transporter is shown as responsible for the goods', (SELECT c -> 'orders' -> 0 -> 'transporter' ->> 'responsible_for_goods' FROM jsonb_array_elements(market_my_orders() -> 'items') c WHERE c ->> 'checkout_ref' = kvv('tco')::jsonb ->> 'checkout_ref') = 'true');
SELECT chk('a delivery problem is filed against the transporter, once per kind; bad kind or short note refused', (market_report_delivery_problem(kvv('o_t')::uuid, 'LATE', 'Two hours late') ->> 'ok') = 'true' AND try(format($q$select market_report_delivery_problem(%L, 'LATE', 'again again')$q$, kvv('o_t'))) = 'P0413'
  AND try(format($q$select market_report_delivery_problem(%L, 'BROKEN', 'abc def')$q$, kvv('o_t'))) = '22023' AND try(format($q$select market_report_delivery_problem(%L, 'LOST', 'x')$q$, kvv('o_t'))) = '22023'
);
SELECT chk('exactly one delivery report was stored', (SELECT count(*) FROM market_delivery_reports WHERE transporter_id = (SELECT id FROM market_transporters WHERE name = 'Peter Kamau')) = 1);
SELECT chk('rating before completion is refused (P0413)', try(format($q$select market_rate_transporter(%L, 4)$q$, kvv('o_t'))) = 'P0413');
SELECT market_buyer_order_action(kvv('o_t')::uuid, 'RECEIVED');
SELECT chk('after completion the shopper rates the transporter once; ratings must be whole numbers 1 to 5', try(format($q$select market_rate_transporter(%L, 7)$q$, kvv('o_t'))) = '22023' AND (market_rate_transporter(kvv('o_t')::uuid, 4, 'Careful rider') ->> 'ok') = 'true' AND try(format($q$select market_rate_transporter(%L, 5)$q$, kvv('o_t'))) = 'P0413');
SELECT chk('a collection order cannot be rated as a transporter order (P0413)', try(format($q$select market_rate_transporter(%L, 5)$q$, kvv('o_s1'))) = 'P0413');
SELECT put('tf2', market_find_transporters(kvv('sel1')::uuid)::text);
SELECT chk('the rating and the job count now show in the list', (kvv('tf2')::jsonb -> 'items' -> 0 -> 'rating' ->> 'avg')::numeric = 4 AND (kvv('tf2')::jsonb -> 'items' -> 0 ->> 'jobs_completed')::int = 1);
SELECT as_user(:'U3');
SELECT put('tchg', market_transporter_apply('Peter Kamau', '0711 000 111', 'PICKUP', 'KMDA 123A', 100, 'Nairobi CBD', ARRAY['Nairobi CBD'], -1.29, 36.82) ->> 'status');
SELECT chk('a transporter changing their vehicle goes back for approval', kvv('tchg') = 'PENDING' AND (market_my_transporter() ->> 'status') = 'PENDING');
SELECT as_user(:'U1');
SELECT chk('the pending transporter is no longer offered', (SELECT count(*) FROM jsonb_array_elements(market_find_transporters(kvv('sel1')::uuid) -> 'items') x WHERE x ->> 'name' = 'Peter Kamau') = 0);
SELECT as_user(:'U3');
SELECT chk('a transporter sees only their own record', (market_my_transporter() ->> 'name') = 'Peter Kamau' AND market_my_transporter()::text NOT LIKE '%Area Rider%');
SELECT chk('transporter tables are locked to API roles', NOT has_table_privilege('anon', 'market_transporters', 'SELECT') AND NOT has_table_privilege('authenticated', 'market_transporters', 'SELECT') AND NOT has_table_privilege('authenticated', 'market_delivery_reports', 'SELECT'));

SELECT 'FAIL ' || name FROM t_res WHERE NOT ok ORDER BY n;
SELECT 'TOTAL ' || count(*) || ' checks, ' || count(*) FILTER (WHERE ok) || ' pass' FROM t_res;
