-- 0010_market_maps.sql   (Umova Market, maps: shops on a map, delivery pin, live delivery tracking, transporter jobs)
-- Run after 0009. Safe to run twice.
--
-- WHO MAY SEE WHICH POINT ON THE MAP (the rules the tests prove)
--   * Visitors / shoppers: a shop only if it chose "share my pin", and then only rounded to about 110 m. Never the exact shop point.
--   * The shopper's DROP pin (where to deliver): only the shopper, the shop that owns THAT order, and the transporter assigned to THAT order.
--   * The COURIER's live point (the shop's own vehicle or the transporter): only while the goods are on the way; seen by the shopper and the shop
--     of that order. It is deleted the moment the order is delivered, cancelled or otherwise leaves "on the way". Only the latest point is kept
--     (no trail, no history).
--   * The shop's exact point: the shop itself, and the transporter assigned to a READY / on-the-way order (they must find the shop).
-- Distances are straight-line and labelled so. A rough road estimate (x1.3) is labelled "estimate". There is no routing service in the database.

ALTER TABLE market_orders ADD COLUMN IF NOT EXISTS delivery_lat numeric(9,6) CHECK (delivery_lat IS NULL OR delivery_lat BETWEEN -90 AND 90);
ALTER TABLE market_orders ADD COLUMN IF NOT EXISTS delivery_lng numeric(9,6) CHECK (delivery_lng IS NULL OR delivery_lng BETWEEN -180 AND 180);
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'market_orders_delivery_pin_pair') THEN
    ALTER TABLE market_orders ADD CONSTRAINT market_orders_delivery_pin_pair CHECK ((delivery_lat IS NULL) = (delivery_lng IS NULL));
  END IF;
END $$;

-- the latest known point of the vehicle on the way (ONE row per order, overwritten)
CREATE TABLE IF NOT EXISTS market_delivery_live (
  order_id uuid PRIMARY KEY REFERENCES market_orders(id) ON DELETE CASCADE,
  lat numeric(9,6) NOT NULL CHECK (lat BETWEEN -90 AND 90), lng numeric(9,6) NOT NULL CHECK (lng BETWEEN -180 AND 180),
  accuracy_m numeric CHECK (accuracy_m IS NULL OR accuracy_m BETWEEN 0 AND 100000),
  by_role text NOT NULL CHECK (by_role IN ('SELLER','TRANSPORTER')), updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE market_delivery_live ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_delivery_live FROM PUBLIC, anon, authenticated;

-- fast "shops in this part of the map"
CREATE INDEX IF NOT EXISTS market_seller_pin_idx ON market_seller_profiles (latitude, longitude) WHERE is_public AND share_pin AND latitude IS NOT NULL;

-- ============================================================ helpers ============================================================
-- the goods are on the way: shop delivery after DISPATCH, or a transporter after the hand-over
CREATE OR REPLACE FUNCTION _mkt_in_transit(o market_orders) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT (o.fulfilment = 'SELLER_DELIVERY' AND o.status = 'DISPATCHED') OR (o.fulfilment = 'TRANSPORTER' AND o.status = 'COLLECTED')
$$;

-- straight-line km to the nearest 0.1 km (for a delivery that is under way; the 0.5 km version is for shop search)
CREATE OR REPLACE FUNCTION _mkt_km_fine(a_lat numeric, a_lng numeric, b_lat numeric, b_lng numeric) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN a_lat IS NULL OR a_lng IS NULL OR b_lat IS NULL OR b_lng IS NULL THEN NULL ELSE
    round((2 * 6371 * asin(least(1, sqrt(power(sin(radians((b_lat - a_lat)::float8) / 2), 2) + cos(radians(a_lat::float8)) * cos(radians(b_lat::float8)) * power(sin(radians((b_lng - a_lng)::float8) / 2), 2)))))::numeric, 1) END
$$;

-- a point must be a real point on earth (and not the 0,0 "null island" a broken phone sends)
CREATE OR REPLACE FUNCTION _mkt_point_ok(p_lat numeric, p_lng numeric) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT p_lat IS NOT NULL AND p_lng IS NOT NULL AND p_lat BETWEEN -90 AND 90 AND p_lng BETWEEN -180 AND 180 AND NOT (abs(p_lat) < 0.0001 AND abs(p_lng) < 0.0001)
$$;

-- the vehicle's point leaves the database as soon as the order is no longer on the way
CREATE OR REPLACE FUNCTION _mkt_live_cleanup() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT _mkt_in_transit(NEW) THEN DELETE FROM market_delivery_live WHERE order_id = NEW.id; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS market_live_cleanup ON market_orders;
CREATE TRIGGER market_live_cleanup AFTER UPDATE OF status ON market_orders FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION _mkt_live_cleanup();

-- ============================================================ shops on the map (visitors allowed) ============================================================
CREATE OR REPLACE FUNCTION market_shops_in_view(p_south numeric, p_west numeric, p_north numeric, p_east numeric, p_limit integer DEFAULT 60) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_south IS NULL OR p_west IS NULL OR p_north IS NULL OR p_east IS NULL
     OR p_south NOT BETWEEN -90 AND 90 OR p_north NOT BETWEEN -90 AND 90 OR p_west NOT BETWEEN -180 AND 180 OR p_east NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'The map area is not valid.' USING ERRCODE = '22023'; END IF;
  IF p_south >= p_north OR p_west >= p_east THEN RAISE EXCEPTION 'The map area is not valid.' USING ERRCODE = '22023'; END IF;
  IF p_north - p_south > 6 OR p_east - p_west > 6 THEN RAISE EXCEPTION 'Zoom in to see shops on the map.' USING ERRCODE = '22023'; END IF;
  RETURN coalesce((SELECT jsonb_agg(row) FROM (
    SELECT jsonb_build_object('id', s.public_id, 'name', s.display_name, 'business_type', s.business_type, 'town', s.town, 'rating', _mkt_rating(s.public_id), 'open_now', _mkt_open_now(s.opening_hours),
           'pin', jsonb_build_object('lat', round(s.latitude, 3), 'lng', round(s.longitude, 3))) AS row
      FROM market_seller_profiles s
     WHERE s.is_public AND s.status = 'ACTIVE' AND s.share_pin AND s.latitude IS NOT NULL
       AND s.latitude BETWEEN p_south AND p_north AND s.longitude BETWEEN p_west AND p_east
       AND EXISTS (SELECT 1 FROM market_listings l WHERE l.tenant_id = s.tenant_id AND l.is_published AND _mkt_visible(l.id))
     ORDER BY s.display_name LIMIT least(greatest(coalesce(p_limit, 60), 1), 100)) q), '[]'::jsonb);
END $$;

-- ============================================================ shopper: where to deliver ============================================================
-- Set (or clear with NULLs) the drop pin on MY order while it is still open. Not for collection orders.
CREATE OR REPLACE FUNCTION market_set_delivery_pin(p_order_id uuid, p_lat numeric, p_lng numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer(); o market_orders;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_buyer FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF o.fulfilment = 'COLLECTION' THEN RAISE EXCEPTION 'You collect this order, so there is nothing to deliver.' USING ERRCODE = 'P0413'; END IF;
  IF o.status NOT IN ('PLACED','ACCEPTED','PREPARING','READY','DISPATCHED','COLLECTED') THEN RAISE EXCEPTION 'This order is % and the delivery place can no longer be changed.', lower(o.status) USING ERRCODE = 'P0413'; END IF;
  IF p_lat IS NULL AND p_lng IS NULL THEN
    UPDATE market_orders SET delivery_lat = NULL, delivery_lng = NULL, updated_at = now() WHERE id = o.id;
    PERFORM _mkt_event(o.id, 'BUYER', 'DELIVERY_PIN_CLEARED', NULL);
    RETURN jsonb_build_object('ok', true, 'pin', NULL);
  END IF;
  IF NOT _mkt_point_ok(p_lat, p_lng) THEN RAISE EXCEPTION 'That is not a valid place on the map.' USING ERRCODE = '22023'; END IF;
  UPDATE market_orders SET delivery_lat = round(p_lat, 5), delivery_lng = round(p_lng, 5), updated_at = now() WHERE id = o.id;
  PERFORM _mkt_event(o.id, 'BUYER', 'DELIVERY_PIN_SET', NULL);   -- the point itself is never written to the event log
  RETURN jsonb_build_object('ok', true, 'pin', jsonb_build_object('lat', round(p_lat, 5), 'lng', round(p_lng, 5)));
END $$;

-- ============================================================ the vehicle shares its point ============================================================
-- The shop (SELLER_DELIVERY orders) or the transporter assigned to the order. Only while the goods are on the way. Repeated calls within 3 seconds are ignored.
CREATE OR REPLACE FUNCTION market_share_location(p_order_id uuid, p_lat numeric, p_lng numeric, p_accuracy_m numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_tenant uuid := get_current_tenant_id(); v_uid uuid := auth.uid(); o market_orders; v_role text; v_n integer;
BEGIN
  IF v_tenant IS NOT NULL THEN
    PERFORM pos_require('sales.create');
    SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_tenant AND fulfilment = 'SELLER_DELIVERY';
    v_role := 'SELLER';
  ELSIF v_uid IS NOT NULL THEN
    SELECT * INTO o FROM market_orders WHERE id = p_order_id AND fulfilment = 'TRANSPORTER'
       AND transporter_id IN (SELECT t.id FROM market_transporters t WHERE t.user_id = v_uid AND t.status = 'APPROVED');
    v_role := 'TRANSPORTER';
  ELSE RAISE EXCEPTION 'Sign in to continue.' USING ERRCODE = '42501'; END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF NOT _mkt_in_transit(o) THEN RAISE EXCEPTION 'You can share your location once the goods are on the way (this order is %).', lower(o.status) USING ERRCODE = 'P0413'; END IF;
  IF NOT _mkt_point_ok(p_lat, p_lng) THEN RAISE EXCEPTION 'That is not a valid place on the map.' USING ERRCODE = '22023'; END IF;
  IF p_accuracy_m IS NOT NULL AND (p_accuracy_m < 0 OR p_accuracy_m > 100000) THEN RAISE EXCEPTION 'The accuracy is not valid.' USING ERRCODE = '22023'; END IF;
  INSERT INTO market_delivery_live (order_id, lat, lng, accuracy_m, by_role) VALUES (o.id, round(p_lat, 5), round(p_lng, 5), round(p_accuracy_m), v_role)
  ON CONFLICT (order_id) DO UPDATE SET lat = EXCLUDED.lat, lng = EXCLUDED.lng, accuracy_m = EXCLUDED.accuracy_m, by_role = EXCLUDED.by_role, updated_at = now()
   WHERE market_delivery_live.updated_at < now() - interval '3 seconds' OR market_delivery_live.by_role <> EXCLUDED.by_role;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'saved', v_n = 1);
END $$;

-- stop sharing right now (the point is deleted)
CREATE OR REPLACE FUNCTION market_stop_sharing_location(p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_tenant uuid := get_current_tenant_id(); v_uid uuid := auth.uid(); o market_orders;
BEGIN
  IF v_tenant IS NOT NULL THEN
    PERFORM pos_require('sales.create');
    SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_tenant;
  ELSIF v_uid IS NOT NULL THEN
    SELECT * INTO o FROM market_orders WHERE id = p_order_id AND transporter_id IN (SELECT t.id FROM market_transporters t WHERE t.user_id = v_uid);
  ELSE RAISE EXCEPTION 'Sign in to continue.' USING ERRCODE = '42501'; END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  DELETE FROM market_delivery_live WHERE order_id = o.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- the vehicle's point as the viewer may see it: only while on the way and not older than 15 minutes
CREATE OR REPLACE FUNCTION _mkt_courier_json(o market_orders) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT CASE WHEN NOT _mkt_in_transit(o) THEN NULL ELSE coalesce(
    (SELECT CASE WHEN d.updated_at >= now() - interval '15 minutes'
                 THEN jsonb_build_object('lat', d.lat, 'lng', d.lng, 'accuracy_m', d.accuracy_m, 'updated_at', d.updated_at, 'by', lower(d.by_role),
                        'km_to_drop', _mkt_km_fine(d.lat, d.lng, o.delivery_lat, o.delivery_lng))
                 ELSE jsonb_build_object('stale', true, 'updated_at', d.updated_at) END
       FROM market_delivery_live d WHERE d.order_id = o.id), jsonb_build_object('waiting', true)) END
$$;
REVOKE ALL ON FUNCTION _mkt_courier_json(market_orders) FROM PUBLIC, anon, authenticated;

-- shopper: where is my order?
CREATE OR REPLACE FUNCTION market_track_order(p_order_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer(); o market_orders;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_buyer;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('ok', true, 'order_id', o.id, 'status', o.status, 'fulfilment', o.fulfilment,
    'can_set_pin', o.fulfilment <> 'COLLECTION' AND o.status IN ('PLACED','ACCEPTED','PREPARING','READY','DISPATCHED','COLLECTED'),
    'on_the_way', _mkt_in_transit(o),
    'delivery_pin', CASE WHEN o.delivery_lat IS NOT NULL THEN jsonb_build_object('lat', o.delivery_lat, 'lng', o.delivery_lng) END,
    'courier', _mkt_courier_json(o));
END $$;

-- shop: where is the shopper, where is my delivery? (the shop's OWN exact point is returned to the shop only)
CREATE OR REPLACE FUNCTION market_seller_order_map(p_order_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders; s market_seller_profiles; v_km numeric;
BEGIN
  PERFORM pos_require('sales.view', 'sales.create');
  v_me := _mkt_seller();
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO s FROM market_seller_profiles WHERE tenant_id = v_me;
  v_km := _mkt_km_fine(s.latitude, s.longitude, o.delivery_lat, o.delivery_lng);
  RETURN jsonb_build_object('ok', true, 'order_id', o.id, 'status', o.status, 'fulfilment', o.fulfilment,
    'shop_pin', CASE WHEN s.latitude IS NOT NULL THEN jsonb_build_object('lat', s.latitude, 'lng', s.longitude) END,
    'delivery_pin', CASE WHEN o.fulfilment <> 'COLLECTION' AND o.delivery_lat IS NOT NULL THEN jsonb_build_object('lat', o.delivery_lat, 'lng', o.delivery_lng) END,
    'straight_km', CASE WHEN o.fulfilment <> 'COLLECTION' THEN v_km END,
    'road_km_estimate', CASE WHEN o.fulfilment <> 'COLLECTION' AND v_km IS NOT NULL THEN round(v_km * 1.3, 1) END,
    'can_share_location', o.fulfilment = 'SELLER_DELIVERY' AND _mkt_in_transit(o),
    'courier', CASE WHEN o.fulfilment <> 'COLLECTION' THEN _mkt_courier_json(o) END);
END $$;

-- transporter: my jobs (only orders assigned to ME that are waiting for pick-up or on the way)
CREATE OR REPLACE FUNCTION market_transporter_jobs() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_u uuid := _mkt_buyer(); t market_transporters;
BEGIN
  SELECT * INTO t FROM market_transporters WHERE user_id = v_u;
  IF NOT FOUND THEN RAISE EXCEPTION 'You are not registered as a transporter.' USING ERRCODE = '42501'; END IF;
  IF t.status <> 'APPROVED' THEN RAISE EXCEPTION 'Your transporter application is %.', lower(t.status) USING ERRCODE = 'P0413'; END IF;
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(x ORDER BY x ->> 'created_at') FROM (
    SELECT jsonb_build_object('order_id', o.id, 'order_ref', o.order_ref, 'status', o.status, 'on_the_way', _mkt_in_transit(o), 'created_at', o.created_at,
        'items', (SELECT coalesce(sum(l.qty), 0) FROM market_order_lines l WHERE l.order_id = o.id),
        'shop', jsonb_build_object('name', o.seller_name, 'town', s.town, 'phone', s.phone,
                 'pin', CASE WHEN s.latitude IS NOT NULL THEN jsonb_build_object('lat', s.latitude, 'lng', s.longitude) END),
        'buyer', jsonb_build_object('name', o.buyer_name, 'phone', o.buyer_phone, 'address', o.delivery_address,
                 'pin', CASE WHEN o.delivery_lat IS NOT NULL THEN jsonb_build_object('lat', o.delivery_lat, 'lng', o.delivery_lng) END),
        'straight_km', _mkt_km_fine(s.latitude, s.longitude, o.delivery_lat, o.delivery_lng),
        'sharing', EXISTS (SELECT 1 FROM market_delivery_live d WHERE d.order_id = o.id AND d.updated_at >= now() - interval '15 minutes')) AS x
      FROM market_orders o JOIN market_seller_profiles s ON s.tenant_id = o.seller_tenant
     WHERE o.transporter_id = t.id AND o.fulfilment = 'TRANSPORTER' AND o.status IN ('READY','COLLECTED')) q), '[]'::jsonb));
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['_mkt_in_transit(market_orders)','_mkt_km_fine(numeric,numeric,numeric,numeric)','_mkt_point_ok(numeric,numeric)','_mkt_live_cleanup()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  REVOKE ALL ON FUNCTION market_shops_in_view(numeric,numeric,numeric,numeric,integer) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION market_shops_in_view(numeric,numeric,numeric,numeric,integer) TO anon, authenticated;
  FOREACH f IN ARRAY ARRAY['market_set_delivery_pin(uuid,numeric,numeric)','market_share_location(uuid,numeric,numeric,numeric)','market_stop_sharing_location(uuid)','market_track_order(uuid)',
                           'market_seller_order_map(uuid)','market_transporter_jobs()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
