-- 0003_market_seller_checkout.sql   (Umova Market, part 3 of 5: seller set-up, multi-seller checkout, order lifecycle)
-- STATUS: STAGING only. Needs 0001 and 0002. Re-runnable.
-- SELLER functions use the normal business session (get_current_tenant_id, pos_require): settings.manage (profile), products.manage (listings), sales.view / sales.create (orders).
-- SHOPPER functions need any signed-in user (auth.uid()).
-- ONE checkout = one parent reference + one child order per seller. Each seller sees only their own child order. Stock is reserved at checkout (so two shoppers cannot take the
-- same last item), released on reject or cancel, and stays counted as "consumed" until the later ERP integration posts the sale (erp_posted).
-- Money: NO payment is taken. A delivery fee is only ever the seller's own flat fee; if the seller set none it is "agreed with the buyer" and is NOT added to any total.
-- Errors: 22023 bad input; 42501 not signed in / not yours / not allowed; P0404 not found; P0409 reference reused for a different basket; P0412 an item is no longer available;
--         P0413 the order is not in a state that allows this; P0414 prices changed (the message carries the new total).

-- ============================================================ seller: profile ============================================================
-- ONE PLACE TO EDIT THE BUSINESS. The shop's name, description, logo, type, opening hours, phone, town, county, map pin and "buyers may collect"
-- are NOT typed again for the market: they are read from My Business Profile (network_business_profiles), its default place
-- (network_business_locations) and the business phone (pos_tenants). The market keeps only what is market-specific: the public switch,
-- share-my-pin, show-phone-to-shoppers, pickup note, estate or street words, and its own delivery fee and note.
-- The copy held in market_seller_profiles exists so search and the public pages stay fast; it is refreshed by _mkt_sync_identity
-- (on every save here, and by triggers when the Business Profile or its places change, see 0009).
CREATE OR REPLACE FUNCTION _mkt_identity(p_tenant uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  -- values are tidied to fit the market's own limits, so nothing typed in My Business Profile can ever make the market refuse or fail
  SELECT jsonb_build_object(
    'display_name', left(coalesce(nullif(btrim(p.display_name), ''), nullif(btrim(t.business_name), '')), 80),
    'description', left(nullif(btrim(p.description), ''), 600),
    'logo_url', CASE WHEN btrim(p.logo_url) ~ '^https://' AND length(btrim(p.logo_url)) <= 500 THEN btrim(p.logo_url) END,
    'business_type', CASE WHEN length(btrim(coalesce(p.business_types[1], ''))) >= 2 THEN left(btrim(p.business_types[1]), 40) ELSE 'Shop' END,
    'opening_hours', CASE WHEN jsonb_typeof(p.opening_hours) = 'object' THEN p.opening_hours ELSE '{}'::jsonb END,
    'collection_enabled', coalesce(p.collection_allowed, true),
    'phone', CASE WHEN btrim(t.phone) ~ '^\+?[0-9 ]{7,16}$' THEN btrim(t.phone) END,
    'county', left(nullif(btrim(l.county), ''), 60), 'town', left(nullif(btrim(l.town), ''), 60),
    'latitude', CASE WHEN l.latitude BETWEEN -90 AND 90 AND l.longitude BETWEEN -180 AND 180 THEN l.latitude END,
    'longitude', CASE WHEN l.latitude BETWEEN -90 AND 90 AND l.longitude BETWEEN -180 AND 180 THEN l.longitude END)
  FROM pos_tenants t
  LEFT JOIN network_business_profiles p ON p.tenant_id = t.id
  LEFT JOIN LATERAL (SELECT x.county, x.town, x.latitude, x.longitude FROM network_business_locations x WHERE x.tenant_id = t.id AND x.is_active
                     ORDER BY x.is_default DESC, x.created_at LIMIT 1) l ON true
  WHERE t.id = p_tenant
$$;
REVOKE ALL ON FUNCTION _mkt_identity(uuid) FROM PUBLIC, anon, authenticated;

-- p_keep = true is for the one-time fill of shops that already exist: a value the Business Profile does not have yet leaves the old market value in place.
CREATE OR REPLACE FUNCTION _mkt_sync_identity(p_tenant uuid, p_keep boolean DEFAULT false) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE i jsonb := _mkt_identity(p_tenant); v_loc boolean;
BEGIN
  IF i IS NULL THEN RETURN; END IF;
  v_loc := (i ->> 'town') IS NOT NULL OR (i ->> 'latitude') IS NOT NULL;
  UPDATE market_seller_profiles m SET
    display_name = coalesce(i ->> 'display_name', m.display_name),
    description = CASE WHEN p_keep THEN coalesce(i ->> 'description', m.description) ELSE i ->> 'description' END,
    logo_url = CASE WHEN p_keep THEN coalesce(i ->> 'logo_url', m.logo_url) ELSE i ->> 'logo_url' END,
    business_type = i ->> 'business_type',
    opening_hours = CASE WHEN p_keep AND (i -> 'opening_hours') = '{}'::jsonb THEN m.opening_hours ELSE i -> 'opening_hours' END,
    collection_enabled = (i ->> 'collection_enabled')::boolean,
    phone = CASE WHEN p_keep THEN coalesce(i ->> 'phone', m.phone) ELSE i ->> 'phone' END,
    county = CASE WHEN v_loc OR NOT p_keep THEN i ->> 'county' ELSE m.county END,
    town = CASE WHEN v_loc OR NOT p_keep THEN i ->> 'town' ELSE m.town END,
    latitude = CASE WHEN v_loc OR NOT p_keep THEN (i ->> 'latitude')::numeric ELSE m.latitude END,
    longitude = CASE WHEN v_loc OR NOT p_keep THEN (i ->> 'longitude')::numeric ELSE m.longitude END,
    updated_at = now()
  WHERE m.tenant_id = p_tenant;
  -- a shop must never stay public, share a pin or show a phone that no longer exists
  UPDATE market_seller_profiles SET is_public = false WHERE tenant_id = p_tenant AND is_public AND (town IS NULL OR (NOT collection_enabled AND NOT delivery_enabled));
  UPDATE market_seller_profiles SET share_pin = false WHERE tenant_id = p_tenant AND share_pin AND latitude IS NULL;
  UPDATE market_seller_profiles SET show_phone = false WHERE tenant_id = p_tenant AND show_phone AND phone IS NULL;
END $$;
REVOKE ALL ON FUNCTION _mkt_sync_identity(uuid, boolean) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION market_save_profile(
  p_share_pin boolean DEFAULT false, p_show_phone boolean DEFAULT false, p_collection_note text DEFAULT NULL, p_estate text DEFAULT NULL,
  p_delivery_enabled boolean DEFAULT false, p_delivery_fee numeric DEFAULT NULL, p_delivery_note text DEFAULT NULL, p_is_public boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_id uuid; i jsonb;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _mkt_seller();
  i := _mkt_identity(v_me);
  IF coalesce(length(btrim(i ->> 'display_name')), 0) < 2 THEN RAISE EXCEPTION 'Set your business name in My Business Profile first.' USING ERRCODE = 'P0413'; END IF;
  IF p_delivery_fee IS NOT NULL AND p_delivery_fee < 0 THEN RAISE EXCEPTION 'The delivery fee cannot be negative.' USING ERRCODE = '22023'; END IF;
  INSERT INTO market_seller_profiles (tenant_id, display_name) VALUES (v_me, i ->> 'display_name') ON CONFLICT (tenant_id) DO NOTHING;
  PERFORM _mkt_sync_identity(v_me, false);
  i := _mkt_identity(v_me);
  IF p_is_public AND (i ->> 'town') IS NULL THEN RAISE EXCEPTION 'Add your shop place, with the town, in My Business Profile before showing the shop to shoppers.' USING ERRCODE = '22023'; END IF;
  IF p_is_public AND NOT (i ->> 'collection_enabled')::boolean AND NOT coalesce(p_delivery_enabled, false) THEN RAISE EXCEPTION 'Allow collection (in My Business Profile) or delivery before showing the shop to shoppers.' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_share_pin, false) AND (i ->> 'latitude') IS NULL THEN RAISE EXCEPTION 'Add a map pin to your shop place in My Business Profile before sharing it.' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_show_phone, false) AND (i ->> 'phone') IS NULL THEN RAISE EXCEPTION 'Add the business phone number before showing it to shoppers.' USING ERRCODE = '22023'; END IF;
  UPDATE market_seller_profiles SET share_pin = coalesce(p_share_pin, false), show_phone = coalesce(p_show_phone, false),
      collection_note = nullif(btrim(p_collection_note), ''), estate = nullif(btrim(p_estate), ''), delivery_enabled = coalesce(p_delivery_enabled, false),
      delivery_fee = p_delivery_fee, delivery_note = nullif(btrim(p_delivery_note), ''), is_public = coalesce(p_is_public, false), updated_at = now()
    WHERE tenant_id = v_me RETURNING public_id INTO v_id;
  RETURN jsonb_build_object('ok', true, 'seller_id', v_id);
END $$;

CREATE OR REPLACE FUNCTION market_my_profile() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s market_seller_profiles; v_me uuid; i jsonb; v_missing jsonb;
BEGIN
  PERFORM pos_require('settings.manage', 'products.manage', 'sales.view', 'sales.create');
  v_me := _mkt_seller(); i := _mkt_identity(v_me);
  v_missing := to_jsonb(array_remove(ARRAY[CASE WHEN coalesce(length(btrim(i ->> 'display_name')), 0) < 2 THEN 'business name' END,
                                           CASE WHEN (i ->> 'town') IS NULL THEN 'shop place with a town' END], NULL));
  SELECT * INTO s FROM market_seller_profiles WHERE tenant_id = v_me;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', true, 'exists', false, 'business', i, 'missing', v_missing); END IF;
  RETURN (to_jsonb(s) - 'tenant_id') || jsonb_build_object('ok', true, 'exists', true, 'business', i, 'missing', v_missing);
END $$;

-- ============================================================ seller: listings ============================================================
CREATE OR REPLACE FUNCTION _mkt_sync(p_tenant uuid) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r record; v_n integer := 0;
BEGIN
  FOR r IN SELECT l.id, p.selling_price AS price, l.last_price FROM market_listings l JOIN lb_products p ON p.id = l.product_id AND p.tenant_id = l.tenant_id
            WHERE l.tenant_id = p_tenant AND p.selling_price IS NOT NULL AND p.selling_price IS DISTINCT FROM l.last_price LOOP
    UPDATE market_listings SET last_price = r.price, price_updated_at = now(), updated_at = now() WHERE id = r.id;
    INSERT INTO market_price_history (listing_id, price) VALUES (r.id, r.price);
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END $$;
REVOKE ALL ON FUNCTION _mkt_sync(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION market_publish_listing(
  p_product_id uuid, p_category text, p_title text DEFAULT NULL, p_brand text DEFAULT NULL, p_pack_size text DEFAULT NULL, p_unit_label text DEFAULT NULL, p_description text DEFAULT NULL,
  p_image_url text DEFAULT NULL, p_product_key text DEFAULT NULL, p_min_qty numeric DEFAULT 1
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_name text; v_title text; v_key text; v_id uuid;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _mkt_seller();
  SELECT name INTO v_name FROM lb_products WHERE id = p_product_id AND tenant_id = v_me AND is_active::text = 'active';
  IF NOT FOUND THEN RAISE EXCEPTION 'That product is not yours or is not active.' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM market_categories WHERE slug = p_category) THEN RAISE EXCEPTION 'Choose a category.' USING ERRCODE = '22023'; END IF;
  IF p_min_qty IS NULL OR p_min_qty <= 0 OR p_min_qty > 10000 THEN RAISE EXCEPTION 'The smallest order must be above zero.' USING ERRCODE = '22023'; END IF;
  v_title := coalesce(nullif(btrim(p_title), ''), v_name);
  IF length(btrim(coalesce(v_title, ''))) < 2 THEN RAISE EXCEPTION 'Give the product a name.' USING ERRCODE = '22023'; END IF;
  v_key := lower(btrim(coalesce(nullif(btrim(p_product_key), ''), v_title || '|' || coalesce(p_brand, '') || '|' || coalesce(p_pack_size, ''))));
  INSERT INTO market_listings (tenant_id, product_id, title, brand, pack_size, unit_label, description, image_url, category, product_key, min_qty)
  VALUES (v_me, p_product_id, btrim(v_title), nullif(btrim(p_brand), ''), nullif(btrim(p_pack_size), ''), nullif(btrim(p_unit_label), ''), nullif(btrim(p_description), ''), nullif(btrim(p_image_url), ''), p_category, v_key, p_min_qty)
  ON CONFLICT (product_id) DO UPDATE SET title = EXCLUDED.title, brand = EXCLUDED.brand, pack_size = EXCLUDED.pack_size, unit_label = EXCLUDED.unit_label, description = EXCLUDED.description,
      image_url = EXCLUDED.image_url, category = EXCLUDED.category, product_key = EXCLUDED.product_key, min_qty = EXCLUDED.min_qty, is_published = true, updated_at = now()
  RETURNING id INTO v_id;
  PERFORM _mkt_sync(v_me);
  RETURN jsonb_build_object('ok', true, 'listing_id', v_id, 'product_key', v_key);
END $$;

CREATE OR REPLACE FUNCTION market_set_listing_published(p_listing_id uuid, p_published boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM pos_require('products.manage');
  UPDATE market_listings SET is_published = coalesce(p_published, false), updated_at = now() WHERE id = p_listing_id AND tenant_id = _mkt_seller();
  IF NOT FOUND THEN RAISE EXCEPTION 'Listing not found.' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('ok', true, 'published', coalesce(p_published, false));
END $$;

CREATE OR REPLACE FUNCTION market_set_tiers(p_listing_id uuid, p_tiers jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; l market_listings; v_retail numeric; t jsonb; v_n integer := 0;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _mkt_seller();
  SELECT * INTO l FROM market_listings WHERE id = p_listing_id AND tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Listing not found.' USING ERRCODE = '42501'; END IF;
  IF p_tiers IS NULL OR jsonb_typeof(p_tiers) <> 'array' OR jsonb_array_length(p_tiers) > 5 THEN RAISE EXCEPTION 'Send up to 5 bulk prices as a list.' USING ERRCODE = '22023'; END IF;
  SELECT selling_price INTO v_retail FROM lb_products WHERE id = l.product_id;
  FOR t IN SELECT * FROM jsonb_array_elements(p_tiers) LOOP
    IF (t ->> 'min_qty')::numeric IS NULL OR (t ->> 'min_qty')::numeric <= l.min_qty THEN RAISE EXCEPTION 'A bulk price must start above the smallest order (%).', l.min_qty USING ERRCODE = '22023'; END IF;
    IF (t ->> 'unit_price')::numeric IS NULL OR (t ->> 'unit_price')::numeric < 0 OR (t ->> 'unit_price')::numeric >= coalesce(v_retail, 0) THEN RAISE EXCEPTION 'A bulk price must be lower than the retail price.' USING ERRCODE = '22023'; END IF;
    IF coalesce(t ->> 'kind', 'BULK') NOT IN ('BULK','WHOLESALE') THEN RAISE EXCEPTION 'The kind must be BULK or WHOLESALE.' USING ERRCODE = '22023'; END IF;
  END LOOP;
  DELETE FROM market_listing_tiers WHERE listing_id = l.id;
  FOR t IN SELECT * FROM jsonb_array_elements(p_tiers) LOOP
    INSERT INTO market_listing_tiers (listing_id, min_qty, unit_price, kind) VALUES (l.id, (t ->> 'min_qty')::numeric, (t ->> 'unit_price')::numeric, coalesce(t ->> 'kind', 'BULK')); v_n := v_n + 1;
  END LOOP;
  RETURN jsonb_build_object('ok', true, 'tiers', v_n);
END $$;

CREATE OR REPLACE FUNCTION market_sync_prices() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN PERFORM pos_require('products.manage'); RETURN jsonb_build_object('ok', true, 'changed', _mkt_sync(_mkt_seller())); END $$;

CREATE OR REPLACE FUNCTION market_my_listings() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('products.manage', 'sales.view');
  v_me := _mkt_seller();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('listing_id', l.id, 'title', l.title, 'image_url', l.image_url, 'category', l.category, 'published', l.is_published, 'retail_price', p.selling_price,
      'on_show', _mkt_visible(l.id),
      'why_hidden', CASE WHEN _mkt_visible(l.id) THEN NULL WHEN NOT l.is_published THEN 'PAUSED' WHEN NOT EXISTS (SELECT 1 FROM market_seller_profiles s WHERE s.tenant_id = l.tenant_id AND s.is_public AND s.status = 'ACTIVE') THEN 'SHOP_NOT_PUBLIC'
                    WHEN p.selling_price IS NULL OR p.selling_price <= 0 THEN 'NO_PRICE' WHEN p.is_active::text <> 'active' THEN 'PRODUCT_INACTIVE' ELSE 'OUT_OF_STOCK' END,
      'tiers', coalesce((SELECT jsonb_agg(jsonb_build_object('min_qty', t.min_qty, 'unit_price', t.unit_price, 'kind', t.kind) ORDER BY t.min_qty) FROM market_listing_tiers t WHERE t.listing_id = l.id), '[]'::jsonb)) ORDER BY l.title)
    FROM market_listings l JOIN lb_products p ON p.id = l.product_id WHERE l.tenant_id = v_me), '[]'::jsonb);
END $$;

-- ============================================================ shopper: checkout ============================================================
CREATE OR REPLACE FUNCTION market_checkout(
  p_client_reference text, p_lines jsonb, p_fulfilment jsonb, p_buyer_name text, p_buyer_phone text, p_note text DEFAULT NULL, p_expected_total numeric DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_buyer uuid; v_hash text; v_co market_checkouts; v_n integer; e jsonb; l market_listings; s market_seller_profiles; v_qty numeric; v_price numeric; v_retail numeric; v_a numeric;
  v_lines jsonb := '[]'::jsonb; v_bad text[] := '{}'; v_pids uuid[]; v_fu jsonb; v_method text; v_addr text; v_fee numeric; v_known boolean; v_ord market_orders; v_ol uuid; v_orders jsonb := '[]'::jsonb;
  v_goods numeric := 0; v_known_total numeric := 0; v_ref text; v_k integer := 0; r record; v_alt numeric; v_track boolean;
BEGIN
  v_buyer := _mkt_buyer();
  IF coalesce(length(btrim(p_client_reference)), 0) NOT BETWEEN 8 AND 80 THEN RAISE EXCEPTION 'A client reference (8 to 80 characters) is required.' USING ERRCODE = '22023'; END IF;
  IF coalesce(length(btrim(p_buyer_name)), 0) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'Enter your name.' USING ERRCODE = '22023'; END IF;
  IF btrim(coalesce(p_buyer_phone, '')) !~ '^\+?[0-9 ]{7,16}$' THEN RAISE EXCEPTION 'Enter a phone number with digits only, for example 0712 345 678.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_note, '')) > 300 THEN RAISE EXCEPTION 'The note is too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) NOT BETWEEN 1 AND 40 THEN RAISE EXCEPTION 'The basket must have 1 to 40 lines.' USING ERRCODE = '22023'; END IF;
  IF p_fulfilment IS NULL OR jsonb_typeof(p_fulfilment) <> 'object' THEN RAISE EXCEPTION 'Choose collection or delivery for each shop.' USING ERRCODE = '22023'; END IF;
  v_hash := md5(concat_ws('|', p_lines::text, p_fulfilment::text, btrim(p_buyer_name), btrim(p_buyer_phone), coalesce(btrim(p_note), '')));

  SELECT * INTO v_co FROM market_checkouts WHERE buyer_id = v_buyer AND client_reference = btrim(p_client_reference);
  IF FOUND THEN
    IF v_co.request_hash <> v_hash THEN RAISE EXCEPTION 'Reference % was already used for a different basket. Nothing was saved.', p_client_reference USING ERRCODE = 'P0409'; END IF;
    RETURN v_co.result || jsonb_build_object('duplicate', true);
  END IF;
  SELECT count(*) INTO v_n FROM market_checkouts WHERE buyer_id = v_buyer AND created_at > now() - interval '24 hours';
  IF v_n >= 30 THEN RAISE EXCEPTION 'Too many orders today. Try again tomorrow.' USING ERRCODE = '22023'; END IF;

  v_ref := 'MK-' || to_char(now() AT TIME ZONE 'Africa/Nairobi', 'YYMM') || '-' || lpad(nextval('market_order_seq')::text, 6, '0');
  INSERT INTO market_checkouts (checkout_ref, buyer_id, client_reference, request_hash, buyer_name, buyer_phone, note, goods_total)
  VALUES (v_ref, v_buyer, btrim(p_client_reference), v_hash, btrim(p_buyer_name), btrim(p_buyer_phone), nullif(btrim(p_note), ''), 0)
  ON CONFLICT (buyer_id, client_reference) DO NOTHING RETURNING * INTO v_co;
  IF NOT FOUND THEN   -- another request with the same reference won the race: answer as a retry
    SELECT * INTO v_co FROM market_checkouts WHERE buyer_id = v_buyer AND client_reference = btrim(p_client_reference);
    IF v_co.request_hash <> v_hash THEN RAISE EXCEPTION 'Reference % was already used for a different basket. Nothing was saved.', p_client_reference USING ERRCODE = 'P0409'; END IF;
    RETURN v_co.result || jsonb_build_object('duplicate', true);
  END IF;

  -- merge repeated listings, then lock the products in a fixed order (two shoppers cannot both take the last item)
  SELECT coalesce(array_agg(DISTINCT l2.product_id ORDER BY l2.product_id), '{}') INTO v_pids FROM market_listings l2 WHERE l2.id IN (SELECT (x ->> 'listing_id')::uuid FROM jsonb_array_elements(p_lines) x);
  PERFORM 1 FROM lb_products WHERE id = ANY (v_pids) ORDER BY id FOR UPDATE;
  FOR r IN SELECT (x ->> 'listing_id')::uuid AS lid, sum((x ->> 'qty')::numeric) AS qty FROM jsonb_array_elements(p_lines) x GROUP BY 1 ORDER BY 1 LOOP
    v_qty := r.qty;
    IF v_qty IS NULL OR v_qty <= 0 OR v_qty > 10000 THEN RAISE EXCEPTION 'Each line needs a quantity above zero.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO l FROM market_listings WHERE id = r.lid;
    IF NOT FOUND OR NOT _mkt_visible(l.id) THEN v_bad := v_bad || coalesce(l.title, 'an item'); CONTINUE; END IF;
    IF v_qty < l.min_qty THEN RAISE EXCEPTION 'The smallest order of "%" is %.', l.title, l.min_qty USING ERRCODE = '22023'; END IF;
    v_a := _mkt_available(l.tenant_id, l.product_id);
    IF v_a IS NOT NULL AND v_a < v_qty THEN v_bad := v_bad || l.title; CONTINUE; END IF;
    v_price := _mkt_unit_price(l.id, v_qty);
    SELECT selling_price INTO v_retail FROM lb_products WHERE id = l.product_id;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('listing_id', l.id, 'qty', v_qty, 'price', v_price, 'retail', v_retail, 'tenant', l.tenant_id));
  END LOOP;
  IF array_length(v_bad, 1) > 0 THEN RAISE EXCEPTION 'No longer available: %. Nothing was ordered.', array_to_string(v_bad, ', ') USING ERRCODE = 'P0412'; END IF;

  -- fulfilment must be chosen for every shop in the basket, and be something that shop offers
  FOR r IN SELECT s2.public_id, s2.tenant_id FROM market_seller_profiles s2 WHERE s2.tenant_id IN (SELECT (x ->> 'tenant')::uuid FROM jsonb_array_elements(v_lines) x) ORDER BY s2.public_id LOOP
    v_fu := p_fulfilment -> (r.public_id::text);
    IF v_fu IS NULL THEN RAISE EXCEPTION 'Choose collection or delivery for every shop in your basket.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO s FROM market_seller_profiles WHERE public_id = r.public_id;
    v_method := v_fu ->> 'method'; v_addr := nullif(btrim(coalesce(v_fu ->> 'address', '')), '');
    IF v_method NOT IN ('COLLECTION','SELLER_DELIVERY','TRANSPORTER') THEN RAISE EXCEPTION 'Unknown way of receiving the goods.' USING ERRCODE = '22023'; END IF;
    IF v_method = 'COLLECTION' AND NOT s.collection_enabled THEN RAISE EXCEPTION '% does not offer collection.', s.display_name USING ERRCODE = '22023'; END IF;
    IF v_method = 'SELLER_DELIVERY' AND NOT s.delivery_enabled THEN RAISE EXCEPTION '% does not deliver.', s.display_name USING ERRCODE = '22023'; END IF;
    IF v_method IN ('SELLER_DELIVERY','TRANSPORTER') AND (v_addr IS NULL OR length(v_addr) NOT BETWEEN 5 AND 300) THEN RAISE EXCEPTION 'Enter the delivery address for %.', s.display_name USING ERRCODE = '22023'; END IF;
    IF v_method = 'TRANSPORTER' THEN
      IF NOT s.collection_enabled THEN RAISE EXCEPTION '% hands goods over at the shop only when collection is offered, so a transporter cannot collect from it.', s.display_name USING ERRCODE = '22023'; END IF;
      IF coalesce(v_fu ->> 'transporter_id', '') !~ '^[0-9a-fA-F-]{36}$' OR NOT EXISTS (SELECT 1 FROM market_transporters t WHERE t.public_id = (v_fu ->> 'transporter_id')::uuid AND t.status = 'APPROVED') THEN
        RAISE EXCEPTION 'Choose an approved transporter for %.', s.display_name USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_addr IS NOT NULL AND length(v_addr) > 300 THEN RAISE EXCEPTION 'The address is too long.' USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_fulfilment) k WHERE k NOT IN (SELECT s3.public_id::text FROM market_seller_profiles s3 WHERE s3.tenant_id IN (SELECT (x ->> 'tenant')::uuid FROM jsonb_array_elements(v_lines) x))) THEN
    RAISE EXCEPTION 'Delivery details were sent for a shop that is not in your basket.' USING ERRCODE = '22023'; END IF;

  -- the total the shopper was shown must still be right
  SELECT coalesce(sum(round((x ->> 'price')::numeric * (x ->> 'qty')::numeric, 2)), 0) INTO v_goods FROM jsonb_array_elements(v_lines) x;
  v_known_total := v_goods + coalesce((SELECT sum(sp.delivery_fee) FROM market_seller_profiles sp WHERE sp.tenant_id IN (SELECT (x ->> 'tenant')::uuid FROM jsonb_array_elements(v_lines) x)
                     AND (p_fulfilment -> (sp.public_id::text) ->> 'method') = 'SELLER_DELIVERY'), 0);
  IF p_expected_total IS NOT NULL AND abs(p_expected_total - v_known_total) > 0.005 THEN
    RAISE EXCEPTION 'Prices have changed. The new total is KES %. Nothing was ordered.', to_char(v_known_total, 'FM999,999,990.00') USING ERRCODE = 'P0414'; END IF;

  -- one child order per shop
  FOR r IN SELECT s4.* FROM market_seller_profiles s4 WHERE s4.tenant_id IN (SELECT (x ->> 'tenant')::uuid FROM jsonb_array_elements(v_lines) x) ORDER BY s4.display_name, s4.public_id LOOP
    v_k := v_k + 1; v_fu := p_fulfilment -> (r.public_id::text); v_method := v_fu ->> 'method'; v_addr := nullif(btrim(coalesce(v_fu ->> 'address', '')), '');
    v_fee := CASE v_method WHEN 'COLLECTION' THEN 0 WHEN 'SELLER_DELIVERY' THEN r.delivery_fee ELSE NULL END;
    v_known := v_method = 'COLLECTION' OR (v_method = 'SELLER_DELIVERY' AND r.delivery_fee IS NOT NULL);
    INSERT INTO market_orders (checkout_id, order_ref, buyer_id, seller_tenant, seller_public_id, seller_name, fulfilment, delivery_address, delivery_fee, fee_known, goods_total, buyer_name, buyer_phone, buyer_note,
                               transporter_id, transporter_name, transporter_phone, transporter_vehicle, transporter_vehicle_reg)
    SELECT v_co.id, v_ref || '-' || v_k, v_buyer, r.tenant_id, r.public_id, r.display_name, v_method, v_addr, v_fee, v_known, 0, v_co.buyer_name, v_co.buyer_phone, v_co.note,
           t.id, t.name, t.phone, t.vehicle_type, t.vehicle_reg
      FROM (SELECT 1) x LEFT JOIN market_transporters t ON v_method = 'TRANSPORTER' AND t.public_id = (v_fu ->> 'transporter_id')::uuid AND t.status = 'APPROVED'
    RETURNING * INTO v_ord;
    IF v_method = 'TRANSPORTER' AND v_ord.transporter_id IS NULL THEN RAISE EXCEPTION 'That transporter is no longer available. Choose another.' USING ERRCODE = '22023'; END IF;
    FOR e IN SELECT x FROM jsonb_array_elements(v_lines) x WHERE (x ->> 'tenant')::uuid = r.tenant_id LOOP
      SELECT * INTO l FROM market_listings WHERE id = (e ->> 'listing_id')::uuid;
      SELECT avg(_mkt_unit_price(o.id, (e ->> 'qty')::numeric)) INTO v_alt FROM market_listings o
       WHERE o.product_key = l.product_key AND o.tenant_id <> l.tenant_id AND o.is_published AND (e ->> 'qty')::numeric >= o.min_qty AND _mkt_visible(o.id);
      INSERT INTO market_order_lines (order_id, listing_id, product_id, title, unit_label, category, product_key, qty, original_price, unit_price, line_total, alt_avg_price)
      VALUES (v_ord.id, l.id, l.product_id, l.title, l.unit_label, l.category, l.product_key, (e ->> 'qty')::numeric, (e ->> 'retail')::numeric, (e ->> 'price')::numeric,
              round((e ->> 'price')::numeric * (e ->> 'qty')::numeric, 2), round(v_alt, 2)) RETURNING id INTO v_ol;
      SELECT coalesce(track_inventory, true) INTO v_track FROM lb_products WHERE id = l.product_id;
      IF v_track THEN INSERT INTO market_reservations (order_line_id, tenant_id, product_id, qty) VALUES (v_ol, l.tenant_id, l.product_id, (e ->> 'qty')::numeric); END IF;
    END LOOP;
    UPDATE market_orders SET goods_total = (SELECT sum(line_total) FROM market_order_lines WHERE order_id = v_ord.id) WHERE id = v_ord.id RETURNING * INTO v_ord;
    PERFORM _mkt_event(v_ord.id, 'BUYER', 'PLACED', jsonb_build_object('fulfilment', v_method));
    v_orders := v_orders || jsonb_build_array(jsonb_build_object('order_id', v_ord.id, 'order_ref', v_ord.order_ref, 'seller_id', v_ord.seller_public_id, 'seller_name', v_ord.seller_name, 'status', 'PLACED',
      'fulfilment', v_method, 'goods_total', v_ord.goods_total, 'delivery_fee', v_ord.delivery_fee, 'fee_known', v_ord.fee_known));
  END LOOP;
  UPDATE market_checkouts SET goods_total = v_goods,
    result = jsonb_build_object('ok', true, 'checkout_id', v_co.id, 'checkout_ref', v_ref, 'goods_total', v_goods, 'known_total', v_known_total, 'orders', v_orders)
   WHERE id = v_co.id RETURNING * INTO v_co;
  RETURN v_co.result || jsonb_build_object('duplicate', false);
END $$;

-- ============================================================ shopper: my orders ============================================================
CREATE OR REPLACE FUNCTION _mkt_order_json(o market_orders, p_for text) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object('order_id', o.id, 'order_ref', o.order_ref, 'status', o.status, 'fulfilment', o.fulfilment, 'delivery_fee', o.delivery_fee, 'fee_known', o.fee_known,
    'goods_total', o.goods_total, 'created_at', o.created_at, 'updated_at', o.updated_at, 'completed_at', o.completed_at, 'buyer_note', o.buyer_note,
    'transporter', CASE WHEN o.fulfilment = 'TRANSPORTER' THEN jsonb_build_object('name', o.transporter_name, 'phone', o.transporter_phone, 'vehicle_type', o.transporter_vehicle, 'vehicle_reg', o.transporter_vehicle_reg,
         'responsible_for_goods', o.status IN ('COLLECTED','COMPLETED'), 'rated', EXISTS (SELECT 1 FROM market_transporter_ratings tr WHERE tr.order_id = o.id)) END, 'seller_note', o.seller_note, 'cancel_reason', o.cancel_reason,
    'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('listing_id', l.listing_id, 'title', l.title, 'unit', l.unit_label, 'qty', l.qty, 'original_price', l.original_price, 'unit_price', l.unit_price,
        'discount', round((l.original_price - l.unit_price) * l.qty, 2), 'line_total', l.line_total) ORDER BY l.title) FROM market_order_lines l WHERE l.order_id = o.id), '[]'::jsonb))
  || CASE WHEN p_for = 'BUYER' THEN jsonb_build_object('seller_id', o.seller_public_id, 'seller_name', o.seller_name, 'delivery_address', o.delivery_address,
        'reviewed', EXISTS (SELECT 1 FROM market_reviews r WHERE r.order_id = o.id),
        'collection_info', CASE WHEN o.fulfilment = 'COLLECTION' AND o.status IN ('ACCEPTED','PREPARING','READY','COLLECTED','COMPLETED')
             THEN (SELECT jsonb_build_object('town', s.town, 'estate', s.estate, 'note', s.collection_note, 'opening_hours', s.opening_hours) FROM market_seller_profiles s WHERE s.tenant_id = o.seller_tenant) END)
     ELSE jsonb_build_object('buyer_name', o.buyer_name, 'buyer_phone', o.buyer_phone, 'delivery_address', o.delivery_address) END
$$;
REVOKE ALL ON FUNCTION _mkt_order_json(market_orders, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION market_my_orders(p_limit integer DEFAULT 20, p_offset integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer();
BEGIN
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(jsonb_build_object('checkout_id', c.id, 'checkout_ref', c.checkout_ref, 'created_at', c.created_at, 'goods_total', c.goods_total,
      'orders', coalesce((SELECT jsonb_agg(_mkt_order_json(o, 'BUYER') ORDER BY o.order_ref) FROM market_orders o WHERE o.checkout_id = c.id), '[]'::jsonb)) ORDER BY c.created_at DESC)
    FROM (SELECT * FROM market_checkouts WHERE buyer_id = v_buyer ORDER BY created_at DESC OFFSET greatest(coalesce(p_offset, 0), 0) LIMIT least(greatest(coalesce(p_limit, 20), 1), 50)) c), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION _mkt_release(p_order uuid) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  UPDATE market_reservations SET status = 'RELEASED' WHERE status = 'ACTIVE' AND order_line_id IN (SELECT id FROM market_order_lines WHERE order_id = p_order)
$$;
REVOKE ALL ON FUNCTION _mkt_release(uuid) FROM PUBLIC, anon, authenticated;

-- shopper: CANCEL (before the shop starts preparing) or RECEIVED (after it is collected or dispatched; this completes the purchase and makes it reviewable)
CREATE OR REPLACE FUNCTION market_buyer_order_action(p_order_id uuid, p_action text, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer(); o market_orders;
BEGIN
  IF p_action NOT IN ('CANCEL','RECEIVED') THEN RAISE EXCEPTION 'Unknown action.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_note, '')) > 300 THEN RAISE EXCEPTION 'The note is too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_buyer FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF p_action = 'CANCEL' THEN
    IF o.status = 'CANCELLED' THEN RETURN jsonb_build_object('ok', true, 'status', o.status, 'duplicate', true); END IF;
    IF o.status NOT IN ('PLACED','ACCEPTED') THEN RAISE EXCEPTION 'This order can no longer be cancelled (it is %).', lower(o.status) USING ERRCODE = 'P0413'; END IF;
    PERFORM _mkt_release(o.id);
    UPDATE market_orders SET status = 'CANCELLED', cancel_reason = nullif(btrim(p_note), ''), updated_at = now() WHERE id = o.id;
    PERFORM _mkt_event(o.id, 'BUYER', 'CANCELLED', jsonb_build_object('reason', nullif(btrim(p_note), '')));
    RETURN jsonb_build_object('ok', true, 'status', 'CANCELLED', 'duplicate', false);
  END IF;
  IF o.status = 'COMPLETED' THEN RETURN jsonb_build_object('ok', true, 'status', o.status, 'duplicate', true); END IF;
  IF o.status NOT IN ('DISPATCHED','COLLECTED') THEN RAISE EXCEPTION 'You can confirm receipt once the goods are collected or dispatched (this order is %).', lower(o.status) USING ERRCODE = 'P0413'; END IF;
  UPDATE market_reservations SET status = 'CONSUMED' WHERE status = 'ACTIVE' AND order_line_id IN (SELECT id FROM market_order_lines WHERE order_id = o.id);
  UPDATE market_orders SET status = 'COMPLETED', completed_at = now(), updated_at = now() WHERE id = o.id;
  PERFORM _mkt_event(o.id, 'BUYER', 'COMPLETED', NULL);
  RETURN jsonb_build_object('ok', true, 'status', 'COMPLETED', 'duplicate', false);
END $$;

-- ============================================================ seller: orders ============================================================
CREATE OR REPLACE FUNCTION market_seller_orders(p_status text DEFAULT NULL, p_limit integer DEFAULT 30, p_offset integer DEFAULT 0) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('sales.view', 'sales.create');
  v_me := _mkt_seller();
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(_mkt_order_json(o, 'SELLER') ORDER BY o.created_at DESC)
    FROM (SELECT * FROM market_orders WHERE seller_tenant = v_me AND (p_status IS NULL OR status = p_status) ORDER BY created_at DESC OFFSET greatest(coalesce(p_offset, 0), 0) LIMIT least(greatest(coalesce(p_limit, 30), 1), 100)) o), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION market_seller_order_action(p_order_id uuid, p_action text, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders; v_to text;
BEGIN
  PERFORM pos_require('sales.create');
  v_me := _mkt_seller();
  IF p_action NOT IN ('ACCEPT','REJECT','PREPARE','READY','DISPATCH','COLLECTED') THEN RAISE EXCEPTION 'Unknown action.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_note, '')) > 300 THEN RAISE EXCEPTION 'The note is too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  v_to := CASE p_action WHEN 'ACCEPT' THEN 'ACCEPTED' WHEN 'REJECT' THEN 'REJECTED' WHEN 'PREPARE' THEN 'PREPARING' WHEN 'READY' THEN 'READY' WHEN 'DISPATCH' THEN 'DISPATCHED' ELSE 'COLLECTED' END;
  IF o.status = v_to THEN RETURN jsonb_build_object('ok', true, 'status', o.status, 'duplicate', true); END IF;
  IF p_action = 'REJECT' AND coalesce(btrim(p_note), '') = '' THEN RAISE EXCEPTION 'Give the shopper a short reason.' USING ERRCODE = '22023'; END IF;
  IF NOT ((p_action = 'ACCEPT' AND o.status = 'PLACED') OR (p_action = 'REJECT' AND o.status IN ('PLACED','ACCEPTED')) OR (p_action = 'PREPARE' AND o.status = 'ACCEPTED')
       OR (p_action = 'READY' AND o.status IN ('ACCEPTED','PREPARING')) OR (p_action = 'DISPATCH' AND o.status = 'READY' AND o.fulfilment = 'SELLER_DELIVERY')
       OR (p_action = 'COLLECTED' AND o.status = 'READY' AND o.fulfilment IN ('COLLECTION','TRANSPORTER'))) THEN
    RAISE EXCEPTION 'This order is % and cannot do "%".', lower(o.status), lower(p_action) USING ERRCODE = 'P0413'; END IF;
  IF p_action = 'REJECT' THEN PERFORM _mkt_release(o.id); END IF;
  UPDATE market_orders SET status = v_to, seller_note = coalesce(nullif(btrim(p_note), ''), seller_note), updated_at = now() WHERE id = o.id;
  PERFORM _mkt_event(o.id, 'SELLER', v_to, jsonb_build_object('note', nullif(btrim(p_note), '')));
  RETURN jsonb_build_object('ok', true, 'status', v_to, 'duplicate', false);
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY[
    'market_save_profile(boolean,boolean,text,text,boolean,numeric,text,boolean)', 'market_my_profile()',
    'market_publish_listing(uuid,text,text,text,text,text,text,text,text,numeric)', 'market_set_listing_published(uuid,boolean)', 'market_set_tiers(uuid,jsonb)', 'market_sync_prices()', 'market_my_listings()',
    'market_checkout(text,jsonb,jsonb,text,text,text,numeric)', 'market_my_orders(integer,integer)', 'market_buyer_order_action(uuid,text,text)', 'market_seller_orders(text,integer,integer)',
    'market_seller_order_action(uuid,text,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
