-- 0002_market_discovery.sql   (Umova Market, part 2 of 5: public discovery, storefronts, comparison data, basket check)
-- STATUS: STAGING only. Needs 0001. Re-runnable.
-- These functions are callable by visitors who are not signed in (anon) because shopping starts before sign-in. They return ONLY what the public may see:
--   listing, price today, whether it is available, the seller's public name, town, rating. NEVER: seller SKU, cost, exact stock, tenant ids, product ids, seller coordinates
--   (a pin is returned, rounded to about 110 m, only for a seller who chose to share it), phone numbers (unless the seller chose to show one).
-- Errors: 22023 bad input; P0404 not found or no longer for sale.

-- OPENING HOURS. A shop may save a weekly timetable in its profile: opening_hours = {"text": "...", "week": {"mon": [["08:00","18:00"]], ..., "sun": []}}.
-- Times are Kenya time (Africa/Nairobi, no daylight saving). A day with no ranges is closed; a range whose end is not after its start runs past midnight
-- ("22:00"-"02:00"), and "00:00"-"24:00" is all day. No "week" (only the free text) or unreadable hours = unknown (NULL): such a shop is never shown as open.
CREATE OR REPLACE FUNCTION _mkt_hm(x text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN x = '24:00' THEN 1440 WHEN x ~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' THEN split_part(x, ':', 1)::int * 60 + split_part(x, ':', 2)::int END
$$;
CREATE OR REPLACE FUNCTION _mkt_open_now(h jsonb, p_at timestamptz DEFAULT now()) RETURNS boolean LANGUAGE plpgsql STABLE AS $$
DECLARE t timestamp := p_at AT TIME ZONE 'Africa/Nairobi'; keys text[] := ARRAY['sun','mon','tue','wed','thu','fri','sat'];
        dow integer := extract(dow FROM t)::int; m integer := extract(hour FROM t)::int * 60 + extract(minute FROM t)::int; w jsonb; r jsonb; o integer; c integer; d text;
BEGIN
  IF h IS NULL OR jsonb_typeof(h) IS DISTINCT FROM 'object' OR jsonb_typeof(h -> 'week') IS DISTINCT FROM 'object' THEN RETURN NULL; END IF;
  w := h -> 'week';
  d := keys[dow + 1];
  IF jsonb_typeof(w -> d) = 'array' THEN
    FOR r IN SELECT * FROM jsonb_array_elements(w -> d) LOOP
      o := _mkt_hm(r ->> 0); c := _mkt_hm(r ->> 1);
      CONTINUE WHEN o IS NULL OR c IS NULL;
      IF c > o THEN IF m >= o AND m < c THEN RETURN true; END IF;
      ELSIF m >= o THEN RETURN true; END IF;
    END LOOP;
  END IF;
  d := keys[((dow + 6) % 7) + 1];                    -- yesterday's late night that runs past midnight
  IF jsonb_typeof(w -> d) = 'array' THEN
    FOR r IN SELECT * FROM jsonb_array_elements(w -> d) LOOP
      o := _mkt_hm(r ->> 0); c := _mkt_hm(r ->> 1);
      CONTINUE WHEN o IS NULL OR c IS NULL;
      IF c < o AND m < c THEN RETURN true; END IF;
    END LOOP;
  END IF;
  RETURN false;
EXCEPTION WHEN others THEN RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION _mkt_card(l market_listings, s market_seller_profiles, p_lat numeric, p_lng numeric) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object(
    'listing_id', l.id, 'title', l.title, 'brand', l.brand, 'pack_size', l.pack_size, 'unit', l.unit_label, 'image_url', l.image_url,
    'category', l.category, 'category_name', (SELECT name FROM market_categories WHERE slug = l.category), 'product_key', l.product_key, 'min_qty', l.min_qty,
    'price', _mkt_unit_price(l.id, l.min_qty),
    'retail_price', (SELECT p.selling_price FROM lb_products p WHERE p.id = l.product_id),
    'bulk', (SELECT jsonb_build_object('min_qty', t.min_qty, 'unit_price', t.unit_price, 'kind', t.kind) FROM market_listing_tiers t WHERE t.listing_id = l.id ORDER BY t.unit_price, t.min_qty LIMIT 1),
    'price_updated_at', l.price_updated_at,
    'seller', jsonb_build_object('id', s.public_id, 'name', s.display_name, 'business_type', s.business_type, 'town', s.town, 'estate', s.estate,
        'rating', _mkt_rating(s.public_id), 'collection', s.collection_enabled, 'delivery', s.delivery_enabled, 'open_now', _mkt_open_now(s.opening_hours)),
    'distance_km', _mkt_km(p_lat, p_lng, s.latitude, s.longitude), 'distance_kind', CASE WHEN s.latitude IS NULL OR p_lat IS NULL THEN NULL ELSE 'STRAIGHT_LINE' END)
$$;

-- search with every filter at once
-- Shops that could be within p_km of a point: a cheap first cut so a search does not measure every shop. It is a SUPERSET on purpose (0.6 km margin
-- for the 0.5 km rounding of shop distances); the exact distance test still runs afterwards. This version uses a box on the latitude/longitude index.
-- 0012 replaces _mkt_near_tenants with a PostGIS version when the extension is available; the box version stays as the fallback.
CREATE INDEX IF NOT EXISTS market_seller_geo_idx ON market_seller_profiles (latitude, longitude) WHERE is_public AND latitude IS NOT NULL;
CREATE OR REPLACE FUNCTION _mkt_near_bbox(p_lat numeric, p_lng numeric, p_km numeric) RETURNS SETOF uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_km numeric := p_km + 0.6; v_dlat numeric := v_km / 110.5; v_dlng numeric := v_km / (111.3 * greatest(cos(radians(least(abs(p_lat) + v_dlat, 89.9)::float8))::numeric, 0.01));
BEGIN
  RETURN QUERY SELECT s.tenant_id FROM market_seller_profiles s
   WHERE s.is_public AND s.latitude IS NOT NULL AND s.latitude BETWEEN p_lat - v_dlat AND p_lat + v_dlat
     AND (abs(p_lng) + v_dlng > 180 OR s.longitude BETWEEN p_lng - v_dlng AND p_lng + v_dlng);
END $$;
CREATE OR REPLACE FUNCTION _mkt_near_tenants(p_lat numeric, p_lng numeric, p_km numeric) RETURNS SETOF uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT _mkt_near_bbox(p_lat, p_lng, p_km)
$$;

-- the signature gained p_open_now: remove the old one so a call by name is not ambiguous
DROP FUNCTION IF EXISTS market_search(text,text,text,numeric,numeric,numeric,text,text,numeric,numeric,numeric,text,text,integer,integer);
CREATE OR REPLACE FUNCTION market_search(
  p_q text DEFAULT NULL, p_category text DEFAULT NULL, p_business_type text DEFAULT NULL, p_min_price numeric DEFAULT NULL, p_max_price numeric DEFAULT NULL,
  p_min_rating numeric DEFAULT NULL, p_shop text DEFAULT NULL, p_purchase_type text DEFAULT 'ANY', p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL,
  p_radius_km numeric DEFAULT NULL, p_place text DEFAULT NULL, p_sort text DEFAULT 'RELEVANCE', p_limit integer DEFAULT 24, p_offset integer DEFAULT 0, p_open_now boolean DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_words text[]; v_lim integer := least(greatest(coalesce(p_limit, 24), 1), 60); v_off integer := greatest(coalesce(p_offset, 0), 0); v_out jsonb; v_total integer;
BEGIN
  IF coalesce(p_purchase_type, 'ANY') NOT IN ('ANY','RETAIL','BULK','WHOLESALE') THEN RAISE EXCEPTION 'Unknown purchase type.' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_sort, 'RELEVANCE') NOT IN ('RELEVANCE','PRICE_ASC','PRICE_DESC','DISTANCE','RATING') THEN RAISE EXCEPTION 'Unknown sort.' USING ERRCODE = '22023'; END IF;
  IF p_radius_km IS NOT NULL AND (p_radius_km <= 0 OR p_radius_km > 500) THEN RAISE EXCEPTION 'The distance must be between 0 and 500 km.' USING ERRCODE = '22023'; END IF;
  IF p_radius_km IS NOT NULL AND (p_lat IS NULL OR p_lng IS NULL) THEN RAISE EXCEPTION 'Choose a location to search by distance.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_q, '')) > 100 OR length(coalesce(p_shop, '')) > 80 THEN RAISE EXCEPTION 'The search text is too long.' USING ERRCODE = '22023'; END IF;
  v_words := string_to_array(lower(btrim(coalesce(p_q, ''))), ' ');
  WITH base AS (
    SELECT l.*, s.public_id AS sp, s.display_name, s.business_type AS btype, s.town, s.estate AS est, s.county AS cty, s.latitude AS lat, s.longitude AS lng, s.share_pin, s.collection_enabled AS ce, s.delivery_enabled AS de,
           (_mkt_rating(s.public_id) ->> 'avg')::numeric AS rating, _mkt_km(p_lat, p_lng, s.latitude, s.longitude) AS km, _mkt_unit_price(l.id, l.min_qty) AS price,
           lower(l.title || ' ' || coalesce(l.brand, '') || ' ' || coalesce(l.pack_size, '') || ' ' || coalesce(l.description, '') || ' ' || coalesce((SELECT name FROM market_categories c WHERE c.slug = l.category), '')
                 || ' ' || s.display_name || ' ' || s.business_type || ' ' || coalesce(s.town, '') || ' ' || coalesce(s.estate, '')) AS hay,
           s AS srow
      FROM market_listings l JOIN market_seller_profiles s ON s.tenant_id = l.tenant_id AND s.is_public AND s.status = 'ACTIVE'
     WHERE l.is_published
       AND (p_category IS NULL OR l.category = p_category)
       AND (p_radius_km IS NULL OR s.tenant_id IN (SELECT _mkt_near_tenants(p_lat, p_lng, p_radius_km)))
       AND (p_open_now IS NOT TRUE OR _mkt_open_now(s.opening_hours) IS TRUE)
       AND (p_business_type IS NULL OR lower(s.business_type) = lower(p_business_type))
       AND (nullif(btrim(coalesce(p_shop, '')), '') IS NULL OR position(lower(btrim(p_shop)) in lower(s.display_name)) > 0)
       AND (nullif(btrim(coalesce(p_place, '')), '') IS NULL OR position(lower(btrim(p_place)) in lower(coalesce(s.town, '') || ' ' || coalesce(s.estate, '') || ' ' || coalesce(s.county, ''))) > 0)
       AND (p_purchase_type IS NULL OR p_purchase_type IN ('ANY','RETAIL')
            OR EXISTS (SELECT 1 FROM market_listing_tiers t WHERE t.listing_id = l.id AND (p_purchase_type = 'BULK' OR t.kind = 'WHOLESALE')))
  ), vis AS (
    SELECT * FROM base b
     WHERE NOT EXISTS (SELECT 1 FROM unnest(v_words) w WHERE w <> '' AND position(w in b.hay) = 0)
       AND (p_min_price IS NULL OR b.price >= p_min_price) AND (p_max_price IS NULL OR b.price <= p_max_price)
       AND (p_min_rating IS NULL OR b.rating >= p_min_rating)
       AND (p_radius_km IS NULL OR (b.km IS NOT NULL AND b.km <= p_radius_km))
       AND _mkt_visible(b.id)
  ), ranked AS (
    SELECT v.*, count(*) OVER () AS total,
           row_number() OVER (ORDER BY CASE WHEN coalesce(p_sort, 'RELEVANCE') = 'PRICE_ASC' THEN price END ASC NULLS LAST,
              CASE WHEN p_sort = 'PRICE_DESC' THEN price END DESC NULLS LAST,
              CASE WHEN p_sort = 'DISTANCE' THEN km END ASC NULLS LAST,
              CASE WHEN p_sort = 'RATING' THEN rating END DESC NULLS LAST,
              CASE WHEN coalesce(p_sort, 'RELEVANCE') = 'RELEVANCE' AND btrim(coalesce(p_q, '')) <> '' AND position(lower(btrim(p_q)) in lower(title)) = 1 THEN 0 ELSE 1 END,
              coalesce(rating, 0) DESC, price ASC, id) AS rn
      FROM vis v
  )
  SELECT coalesce(jsonb_agg(_mkt_card(l, r.srow, p_lat, p_lng) || jsonb_build_object('seller_pin', CASE WHEN r.share_pin THEN jsonb_build_object('lat', round(r.lat, 3), 'lng', round(r.lng, 3)) END) ORDER BY r.rn), '[]'::jsonb),
         coalesce(max(r.total), 0)
    INTO v_out, v_total
    FROM ranked r JOIN market_listings l ON l.id = r.id
   WHERE r.rn > v_off AND r.rn <= v_off + v_lim;
  RETURN jsonb_build_object('ok', true, 'total', v_total, 'items', v_out);
END $$;

CREATE OR REPLACE FUNCTION market_categories() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('slug', c.slug, 'name', c.name, 'count', (SELECT count(*) FROM market_listings l WHERE l.category = c.slug AND _mkt_visible(l.id))) ORDER BY c.sort, c.name), '[]'::jsonb)
  FROM market_categories c
$$;
CREATE OR REPLACE FUNCTION market_business_types() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(jsonb_agg(t ORDER BY t), '[]'::jsonb) FROM (SELECT DISTINCT business_type AS t FROM market_seller_profiles WHERE is_public AND status = 'ACTIVE') x
$$;
CREATE OR REPLACE FUNCTION market_find_places(p_q text DEFAULT NULL) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('name', name, 'county', county, 'kind', kind, 'lat', latitude, 'lng', longitude) ORDER BY (kind = 'TOWN') DESC, name), '[]'::jsonb)
  FROM (SELECT * FROM market_places WHERE nullif(btrim(coalesce(p_q, '')), '') IS NULL OR position(lower(btrim(p_q)) in lower(name || ' ' || coalesce(county, ''))) > 0 ORDER BY name LIMIT 15) x
$$;

-- one product, with its bulk prices and the other shops that sell the same product
CREATE OR REPLACE FUNCTION market_listing_detail(p_listing_id uuid, p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE l market_listings; s market_seller_profiles;
BEGIN
  SELECT * INTO l FROM market_listings WHERE id = p_listing_id;
  IF NOT FOUND OR NOT _mkt_visible(l.id) THEN RAISE EXCEPTION 'This product is not available.' USING ERRCODE = 'P0404'; END IF;
  SELECT * INTO s FROM market_seller_profiles WHERE tenant_id = l.tenant_id;
  RETURN _mkt_card(l, s, p_lat, p_lng) || jsonb_build_object(
    'description', l.description,
    'tiers', coalesce((SELECT jsonb_agg(jsonb_build_object('min_qty', t.min_qty, 'unit_price', least(t.unit_price, _mkt_unit_price(l.id, 0.000001))::numeric, 'kind', t.kind) ORDER BY t.min_qty) FROM market_listing_tiers t WHERE t.listing_id = l.id), '[]'::jsonb),
    'also_sold_by', coalesce((SELECT jsonb_agg(_mkt_card(o, os, p_lat, p_lng) ORDER BY _mkt_unit_price(o.id, o.min_qty))
        FROM market_listings o JOIN market_seller_profiles os ON os.tenant_id = o.tenant_id AND os.is_public AND os.status = 'ACTIVE'
       WHERE o.product_key = l.product_key AND o.id <> l.id AND o.is_published AND _mkt_visible(o.id)), '[]'::jsonb));
END $$;

-- a public storefront
CREATE OR REPLACE FUNCTION market_seller(p_seller_id uuid, p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s market_seller_profiles;
BEGIN
  SELECT * INTO s FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'P0404'; END IF;
  RETURN jsonb_build_object('id', s.public_id, 'name', s.display_name, 'description', s.description, 'logo_url', s.logo_url, 'business_type', s.business_type,
    'county', s.county, 'town', s.town, 'estate', s.estate, 'opening_hours', s.opening_hours, 'open_now', _mkt_open_now(s.opening_hours), 'phone', CASE WHEN s.show_phone THEN s.phone END,
    'collection', s.collection_enabled, 'delivery', s.delivery_enabled, 'delivery_fee', CASE WHEN s.delivery_enabled THEN s.delivery_fee END, 'delivery_note', CASE WHEN s.delivery_enabled THEN s.delivery_note END,
    'rating', _mkt_rating(s.public_id), 'distance_km', _mkt_km(p_lat, p_lng, s.latitude, s.longitude),
    'pin', CASE WHEN s.share_pin AND s.latitude IS NOT NULL THEN jsonb_build_object('lat', round(s.latitude, 3), 'lng', round(s.longitude, 3)) END,
    'categories', coalesce((SELECT jsonb_agg(jsonb_build_object('slug', c.slug, 'name', c.name, 'count', n.n) ORDER BY c.sort)
        FROM market_categories c JOIN LATERAL (SELECT count(*) AS n FROM market_listings l WHERE l.tenant_id = s.tenant_id AND l.category = c.slug AND _mkt_visible(l.id)) n ON n.n > 0), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION market_seller_listings(p_seller_id uuid, p_q text DEFAULT NULL, p_category text DEFAULT NULL, p_sort text DEFAULT 'RELEVANCE', p_limit integer DEFAULT 24, p_offset integer DEFAULT 0,
  p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s market_seller_profiles; v_words text[]; v_out jsonb; v_total integer;
BEGIN
  SELECT * INTO s FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'P0404'; END IF;
  IF coalesce(p_sort, 'RELEVANCE') NOT IN ('RELEVANCE','PRICE_ASC','PRICE_DESC') THEN RAISE EXCEPTION 'Unknown sort.' USING ERRCODE = '22023'; END IF;
  v_words := string_to_array(lower(btrim(coalesce(p_q, ''))), ' ');
  SELECT coalesce(jsonb_agg(_mkt_card(l, s, p_lat, p_lng) ORDER BY r.rn), '[]'::jsonb), coalesce(max(r.total), 0) INTO v_out, v_total
    FROM (SELECT l2.id, count(*) OVER () AS total,
                 row_number() OVER (ORDER BY CASE WHEN p_sort = 'PRICE_ASC' THEN _mkt_unit_price(l2.id, l2.min_qty) END ASC NULLS LAST,
                                             CASE WHEN p_sort = 'PRICE_DESC' THEN _mkt_unit_price(l2.id, l2.min_qty) END DESC NULLS LAST, l2.title, l2.id) AS rn
            FROM market_listings l2
           WHERE l2.tenant_id = s.tenant_id AND l2.is_published AND (p_category IS NULL OR l2.category = p_category) AND _mkt_visible(l2.id)
             AND NOT EXISTS (SELECT 1 FROM unnest(v_words) w WHERE w <> '' AND position(w in lower(l2.title || ' ' || coalesce(l2.brand, '') || ' ' || coalesce(l2.pack_size, ''))) = 0)) r
    JOIN market_listings l ON l.id = r.id
   WHERE r.rn > greatest(coalesce(p_offset, 0), 0) AND r.rn <= greatest(coalesce(p_offset, 0), 0) + least(greatest(coalesce(p_limit, 24), 1), 60);
  RETURN jsonb_build_object('ok', true, 'total', v_total, 'items', v_out);
END $$;

-- verified reviews of a shop (a review exists only for a completed order). No buyer identity is returned.
CREATE OR REPLACE FUNCTION market_seller_reviews(p_seller_id uuid, p_limit integer DEFAULT 10, p_offset integer DEFAULT 0) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE') THEN RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'P0404'; END IF;
  RETURN jsonb_build_object('ok', true, 'summary', _mkt_rating(p_seller_id),
    'averages', (SELECT jsonb_build_object('quality', round(avg(r_quality), 1), 'description', round(avg(r_description), 1), 'price', round(avg(r_price), 1), 'communication', round(avg(r_communication), 1),
                 'preparation', round(avg(r_preparation), 1), 'fulfilment', round(avg(r_fulfilment), 1)) FROM market_reviews WHERE seller_public_id = p_seller_id AND status = 'VISIBLE'),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('overall', r.r_overall, 'comment', r.comment, 'reply', r.reply, 'replied_at', r.replied_at, 'at', r.created_at, 'verified', true) ORDER BY r.created_at DESC)
      FROM (SELECT * FROM market_reviews WHERE seller_public_id = p_seller_id AND status = 'VISIBLE' ORDER BY created_at DESC OFFSET greatest(coalesce(p_offset, 0), 0) LIMIT least(greatest(coalesce(p_limit, 10), 1), 50)) r), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION market_nearby_sellers(p_lat numeric, p_lng numeric, p_radius_km numeric DEFAULT 10, p_limit integer DEFAULT 20) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_lat IS NULL OR p_lng IS NULL THEN RAISE EXCEPTION 'Choose a location first.' USING ERRCODE = '22023'; END IF;
  IF p_radius_km IS NULL OR p_radius_km <= 0 OR p_radius_km > 500 THEN RAISE EXCEPTION 'The distance must be between 0 and 500 km.' USING ERRCODE = '22023'; END IF;
  RETURN coalesce((SELECT jsonb_agg(row ORDER BY (row ->> 'distance_km')::numeric) FROM (
    SELECT jsonb_build_object('id', s.public_id, 'name', s.display_name, 'business_type', s.business_type, 'town', s.town, 'estate', s.estate, 'rating', _mkt_rating(s.public_id), 'open_now', _mkt_open_now(s.opening_hours),
           'distance_km', _mkt_km(p_lat, p_lng, s.latitude, s.longitude), 'pin', CASE WHEN s.share_pin THEN jsonb_build_object('lat', round(s.latitude, 3), 'lng', round(s.longitude, 3)) END) AS row
      FROM market_seller_profiles s
     WHERE s.is_public AND s.status = 'ACTIVE' AND s.latitude IS NOT NULL AND s.tenant_id IN (SELECT _mkt_near_tenants(p_lat, p_lng, p_radius_km))
       AND _mkt_km(p_lat, p_lng, s.latitude, s.longitude) <= p_radius_km
       AND EXISTS (SELECT 1 FROM market_listings l WHERE l.tenant_id = s.tenant_id AND l.is_published AND _mkt_visible(l.id))
     ORDER BY _mkt_km(p_lat, p_lng, s.latitude, s.longitude), s.display_name
     LIMIT least(greatest(coalesce(p_limit, 20), 1), 50)) q), '[]'::jsonb);
END $$;

-- data for the basket comparison: for each wanted item (a product_key and a quantity) every shop that can supply that quantity today, priced for that quantity.
-- Delivery fee is the shop's own flat fee, or null when it is "agreed with the buyer": it is NEVER guessed.
CREATE OR REPLACE FUNCTION market_offers_for_keys(p_items jsonb, p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE e jsonb; v_out jsonb := '{}'::jsonb; v_key text; v_qty numeric; v_n integer := 0;
BEGIN
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN RAISE EXCEPTION 'Send a list of items.' USING ERRCODE = '22023'; END IF;
  IF jsonb_array_length(p_items) > 40 THEN RAISE EXCEPTION 'A list can have at most 40 items.' USING ERRCODE = '22023'; END IF;
  FOR e IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_key := e ->> 'key'; v_qty := (e ->> 'qty')::numeric; v_n := v_n + 1;
    IF coalesce(v_key, '') = '' OR v_qty IS NULL OR v_qty <= 0 OR v_qty > 10000 THEN RAISE EXCEPTION 'Each item needs a key and a quantity above zero.' USING ERRCODE = '22023'; END IF;
    v_out := v_out || jsonb_build_object(v_key, coalesce((
      SELECT jsonb_agg(jsonb_build_object('listing_id', l.id, 'title', l.title, 'seller_id', s.public_id, 'seller_name', s.display_name, 'town', s.town, 'unit_price', _mkt_unit_price(l.id, v_qty),
                'qty', v_qty, 'line_total', round(_mkt_unit_price(l.id, v_qty) * v_qty, 2), 'rating', _mkt_rating(s.public_id), 'distance_km', _mkt_km(p_lat, p_lng, s.latitude, s.longitude),
                'collection', s.collection_enabled, 'delivery', s.delivery_enabled, 'delivery_fee', CASE WHEN s.delivery_enabled THEN s.delivery_fee END) ORDER BY _mkt_unit_price(l.id, v_qty))
        FROM market_listings l JOIN market_seller_profiles s ON s.tenant_id = l.tenant_id AND s.is_public AND s.status = 'ACTIVE'
       WHERE l.product_key = v_key AND l.is_published AND v_qty >= l.min_qty AND _mkt_visible(l.id)
         AND (_mkt_available(l.tenant_id, l.product_id) IS NULL OR _mkt_available(l.tenant_id, l.product_id) >= v_qty)), '[]'::jsonb));
  END LOOP;
  RETURN v_out;
END $$;

-- check a basket before checkout: current price, still for sale, grouped by shop. Never says how many are in stock, only whether the quantity can be supplied.
CREATE OR REPLACE FUNCTION market_validate_basket(p_lines jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE e jsonb; l market_listings; s market_seller_profiles; v_qty numeric; v_price numeric; v_a numeric; v_lines jsonb := '[]'::jsonb; v_ok boolean := true; v_reason text;
BEGIN
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) = 0 THEN RAISE EXCEPTION 'The basket is empty.' USING ERRCODE = '22023'; END IF;
  IF jsonb_array_length(p_lines) > 40 THEN RAISE EXCEPTION 'A basket can have at most 40 lines.' USING ERRCODE = '22023'; END IF;
  FOR e IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
    v_qty := (e ->> 'qty')::numeric; v_reason := NULL; v_price := NULL;
    IF v_qty IS NULL OR v_qty <= 0 OR v_qty > 10000 THEN RAISE EXCEPTION 'Each line needs a quantity above zero.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO l FROM market_listings WHERE id = (e ->> 'listing_id')::uuid;
    IF NOT FOUND OR NOT _mkt_visible(l.id) THEN v_reason := 'UNAVAILABLE';
    ELSIF v_qty < l.min_qty THEN v_reason := 'BELOW_MIN';
    ELSE
      v_a := _mkt_available(l.tenant_id, l.product_id);
      IF v_a IS NOT NULL AND v_a < v_qty THEN v_reason := 'NOT_ENOUGH'; END IF;
      v_price := _mkt_unit_price(l.id, v_qty);
    END IF;
    IF v_reason IS NOT NULL THEN v_ok := false; END IF;
    SELECT * INTO s FROM market_seller_profiles WHERE tenant_id = l.tenant_id;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('listing_id', e ->> 'listing_id', 'qty', v_qty, 'ok', v_reason IS NULL, 'reason', v_reason,
      'title', l.title, 'unit_price', v_price, 'line_total', CASE WHEN v_price IS NOT NULL AND v_reason IS NULL THEN round(v_price * v_qty, 2) END, 'min_qty', l.min_qty,
      'seller_id', s.public_id, 'seller_name', s.display_name, 'collection', s.collection_enabled, 'delivery', s.delivery_enabled, 'delivery_fee', CASE WHEN s.delivery_enabled THEN s.delivery_fee END));
  END LOOP;
  RETURN jsonb_build_object('ok', v_ok, 'lines', v_lines,
    'goods_total', (SELECT coalesce(sum((x ->> 'line_total')::numeric), 0) FROM jsonb_array_elements(v_lines) x),
    'by_seller', coalesce((SELECT jsonb_agg(jsonb_build_object('seller_id', g.sid, 'seller_name', g.sname, 'subtotal', g.sub) ORDER BY g.sname)
        FROM (SELECT x ->> 'seller_id' AS sid, max(x ->> 'seller_name') AS sname, sum((x ->> 'line_total')::numeric) AS sub FROM jsonb_array_elements(v_lines) x WHERE (x ->> 'ok')::boolean GROUP BY 1) g), '[]'::jsonb));
END $$;

DO $$ DECLARE f text; BEGIN
  REVOKE ALL ON FUNCTION _mkt_card(market_listings, market_seller_profiles, numeric, numeric) FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON FUNCTION _mkt_open_now(jsonb,timestamptz) FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON FUNCTION _mkt_hm(text) FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON FUNCTION _mkt_near_bbox(numeric,numeric,numeric) FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON FUNCTION _mkt_near_tenants(numeric,numeric,numeric) FROM PUBLIC, anon, authenticated;
  FOREACH f IN ARRAY ARRAY[
    'market_search(text,text,text,numeric,numeric,numeric,text,text,numeric,numeric,numeric,text,text,integer,integer,boolean)', 'market_categories()', 'market_business_types()', 'market_find_places(text)',
    'market_listing_detail(uuid,numeric,numeric)', 'market_seller(uuid,numeric,numeric)', 'market_seller_listings(uuid,text,text,text,integer,integer,numeric,numeric)', 'market_seller_reviews(uuid,integer,integer)',
    'market_nearby_sellers(numeric,numeric,numeric,integer)', 'market_offers_for_keys(jsonb,numeric,numeric)', 'market_validate_basket(jsonb)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated', f);
  END LOOP;
END $$;
