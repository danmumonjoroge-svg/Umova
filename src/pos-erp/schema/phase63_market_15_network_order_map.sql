-- 0015_network_order_map.sql   (maps step G: a map for a B2B network order: where it leaves from and where it should arrive)
-- Run after 0014 AND after the network phases (phase 36, 57, 61). If the network tables are not in the database it says so and does nothing. Safe to run twice.
--
-- RULES
--   * The same single backend and the same network orders: no new order table, no second platform. This only adds WHICH of each business's own saved places an order uses.
--   * The supplier picks the place the goods leave from (one of its active places); the buyer picks the place they should arrive at (one of its active places).
--   * Each side always sees its own place fully. The OTHER business sees the label, town and map pin of that place ONLY while the order is CONFIRMED, PREPARING,
--     DISPATCHED or PARTIALLY_RECEIVED. Before confirmation and after the order is closed they see label and town only, never the pin.
--   * No driver tracking here: drivers of B2B trips are not app users (a vehicle label and a phone number are recorded on the trip). The map shows the route
--     between the two places (straight line, road figure is an estimate) and the trip steps recorded by the supplier. Nothing is sent live.
--   * Prices, quantities and the other business's other places are never returned.
DO $$ BEGIN
  IF to_regclass('public.network_orders') IS NULL OR to_regclass('public.network_business_locations') IS NULL OR to_regclass('public.network_shipments') IS NULL THEN
    RAISE NOTICE '0015 skipped: the network order tables are not in this database (apply phases 36, 57 and 61 first).';
  END IF;
END $$;

DO $mig$ BEGIN
IF to_regclass('public.network_orders') IS NULL OR to_regclass('public.network_business_locations') IS NULL OR to_regclass('public.network_shipments') IS NULL THEN RETURN; END IF;

CREATE TABLE IF NOT EXISTS network_order_places (
  order_id uuid PRIMARY KEY REFERENCES network_orders(id) ON DELETE CASCADE,
  dispatch_location_id uuid REFERENCES network_business_locations(id),
  receive_location_id uuid REFERENCES network_business_locations(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE network_order_places ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON network_order_places FROM PUBLIC, anon, authenticated;

EXECUTE $f$
CREATE OR REPLACE FUNCTION network_set_order_place(p_order_id uuid, p_side text, p_location_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $b$
DECLARE v_me uuid; o network_orders; l network_business_locations;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.receive', 'sales.create');
  v_me := _net_me();
  IF p_side NOT IN ('DISPATCH', 'RECEIVE') THEN RAISE EXCEPTION 'Choose dispatch or receive.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO o FROM network_orders WHERE id = p_order_id AND (buyer_tenant = v_me OR supplier_tenant = v_me);
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF (p_side = 'DISPATCH' AND o.supplier_tenant <> v_me) OR (p_side = 'RECEIVE' AND o.buyer_tenant <> v_me) THEN
    RAISE EXCEPTION 'Only the supplier chooses where the goods leave from, and only the buyer chooses where they arrive.' USING ERRCODE = '42501'; END IF;
  IF o.status IN ('RECEIVED', 'CANCELLED') THEN RAISE EXCEPTION 'This order is closed.' USING ERRCODE = 'P0413'; END IF;
  IF p_location_id IS NOT NULL THEN
    SELECT * INTO l FROM network_business_locations WHERE id = p_location_id AND tenant_id = v_me AND is_active;
    IF NOT FOUND THEN RAISE EXCEPTION 'Choose one of your own places that is switched on.' USING ERRCODE = '22023'; END IF;
  END IF;
  INSERT INTO network_order_places (order_id, dispatch_location_id, receive_location_id)
    VALUES (o.id, CASE WHEN p_side = 'DISPATCH' THEN p_location_id END, CASE WHEN p_side = 'RECEIVE' THEN p_location_id END)
  ON CONFLICT (order_id) DO UPDATE SET
    dispatch_location_id = CASE WHEN p_side = 'DISPATCH' THEN p_location_id ELSE network_order_places.dispatch_location_id END,
    receive_location_id = CASE WHEN p_side = 'RECEIVE' THEN p_location_id ELSE network_order_places.receive_location_id END, updated_at = now();
  RETURN jsonb_build_object('ok', true);
END $b$
$f$;

EXECUTE $f$
CREATE OR REPLACE FUNCTION network_order_map(p_order_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$
DECLARE v_me uuid; o network_orders; p network_order_places; d network_business_locations; r network_business_locations;
        v_live boolean; v_buyer boolean; v_d jsonb; v_r jsonb; v_km numeric; v_show_d boolean; v_show_r boolean;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.receive', 'sales.view', 'sales.create');
  v_me := _net_me();
  SELECT * INTO o FROM network_orders WHERE id = p_order_id AND (buyer_tenant = v_me OR supplier_tenant = v_me);
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  v_buyer := o.buyer_tenant = v_me;
  v_live := o.status IN ('CONFIRMED', 'PREPARING', 'DISPATCHED', 'PARTIALLY_RECEIVED');
  SELECT * INTO p FROM network_order_places WHERE order_id = o.id;
  SELECT * INTO d FROM network_business_locations WHERE id = p.dispatch_location_id AND tenant_id = o.supplier_tenant AND is_active;
  SELECT * INTO r FROM network_business_locations WHERE id = p.receive_location_id AND tenant_id = o.buyer_tenant AND is_active;
  v_show_d := d.id IS NOT NULL AND (NOT v_buyer OR v_live);      -- the supplier always sees its own; the buyer only while the order is live
  v_show_r := r.id IS NOT NULL AND (v_buyer OR v_live);
  v_d := CASE WHEN d.id IS NULL THEN NULL ELSE jsonb_build_object('label', d.label, 'town', d.town, 'mine', NOT v_buyer)
          || CASE WHEN v_show_d THEN jsonb_build_object('lat', d.latitude, 'lng', d.longitude) ELSE jsonb_build_object('pin_hidden', true) END
          || CASE WHEN NOT v_buyer THEN jsonb_build_object('address', d.address_text, 'location_id', d.id) ELSE '{}'::jsonb END END;
  v_r := CASE WHEN r.id IS NULL THEN NULL ELSE jsonb_build_object('label', r.label, 'town', r.town, 'mine', v_buyer)
          || CASE WHEN v_show_r THEN jsonb_build_object('lat', r.latitude, 'lng', r.longitude) ELSE jsonb_build_object('pin_hidden', true) END
          || CASE WHEN v_buyer THEN jsonb_build_object('address', r.address_text, 'location_id', r.id) ELSE '{}'::jsonb END END;
  IF v_show_d AND v_show_r THEN
    v_km := round(2 * 6371 * asin(least(1, sqrt(power(sin(radians((r.latitude - d.latitude)::float8) / 2), 2) + cos(radians(d.latitude::float8)) * cos(radians(r.latitude::float8)) * power(sin(radians((r.longitude - d.longitude)::float8) / 2), 2)))) * 2)::numeric / 2;
  END IF;
  RETURN jsonb_build_object('ok', true, 'order_ref', o.order_ref, 'status', o.status, 'delivery_method', o.delivery_method, 'side', CASE WHEN v_buyer THEN 'BUYER' ELSE 'SUPPLIER' END,
    'dispatch', v_d, 'receive', v_r, 'straight_km', v_km, 'road_km_estimate', CASE WHEN v_km IS NULL THEN NULL ELSE round(v_km * 1.3 * 2) / 2 END,
    'trips', coalesce((SELECT jsonb_agg(jsonb_build_object('no', s.shipment_no, 'status', s.status, 'vehicle', s.vehicle_label, 'expected_date', s.expected_date) ORDER BY s.shipment_no)
                         FROM network_shipments s WHERE s.order_id = o.id), '[]'::jsonb));
END $b$
$f$;

REVOKE ALL ON FUNCTION network_set_order_place(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION network_set_order_place(uuid, text, uuid) TO authenticated;
REVOKE ALL ON FUNCTION network_order_map(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION network_order_map(uuid) TO authenticated;
END $mig$;
