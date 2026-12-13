-- 0014_market_transport_rates.sql   (Umova Market, maps step F: an ESTIMATE of the transport charge)
-- Run after 0013. Safe to run twice.
--
-- WHAT THIS IS, AND IS NOT
--   * A table of rates per vehicle type: a base amount, an amount per km and a minimum. Umova staff own it (changed in SQL or, later, a staff screen).
--   * An ESTIMATE shown to the shopper next to each transporter's vehicle: charge = max(minimum, base + per km x road km), rounded to the nearest KES 10,
--     where road km = the straight line from the shop to the shopper's chosen place x 1.3 (the same labelled estimate used elsewhere), rounded to 0.5 km.
--   * It is NOT a price and NOT a promise. The shopper and the transporter still agree the price themselves; Umova Market never charges it.
--   * The rates below are STARTING FIGURES chosen by the developer so the screen can be tried. They are marked confirmed = false, and the screen says so,
--     until Umova confirms them with market_set_transport_rate(..., confirmed => true).
-- Only the shopper's own chosen place and the shop's pin (rounded to 0.5 km in the answer) are used; no coordinates of the shop are returned.

CREATE TABLE IF NOT EXISTS market_transport_rates (
  vehicle_type text PRIMARY KEY CHECK (vehicle_type IN ('BODA','TUKTUK','CAR','PICKUP','VAN','LORRY')),
  base_fee numeric(10,2) NOT NULL CHECK (base_fee >= 0 AND base_fee <= 100000),
  per_km numeric(10,2) NOT NULL CHECK (per_km >= 0 AND per_km <= 10000),
  min_charge numeric(10,2) NOT NULL CHECK (min_charge >= 0 AND min_charge <= 100000),
  confirmed boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE market_transport_rates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_transport_rates FROM PUBLIC, anon, authenticated;

INSERT INTO market_transport_rates (vehicle_type, base_fee, per_km, min_charge) VALUES
  ('BODA', 50, 30, 100), ('TUKTUK', 100, 40, 150), ('CAR', 200, 50, 300), ('PICKUP', 300, 60, 400), ('VAN', 400, 70, 500), ('LORRY', 1000, 120, 1500)
ON CONFLICT (vehicle_type) DO NOTHING;

-- staff only (not granted to the app): change a rate; confirming is a separate, deliberate choice
CREATE OR REPLACE FUNCTION market_set_transport_rate(p_vehicle text, p_base_fee numeric, p_per_km numeric, p_min_charge numeric, p_confirmed boolean DEFAULT true) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_base_fee IS NULL OR p_per_km IS NULL OR p_min_charge IS NULL OR p_base_fee < 0 OR p_per_km < 0 OR p_min_charge < 0 THEN RAISE EXCEPTION 'Amounts must be zero or more.' USING ERRCODE = '22023'; END IF;
  UPDATE market_transport_rates SET base_fee = p_base_fee, per_km = p_per_km, min_charge = p_min_charge, confirmed = coalesce(p_confirmed, false), updated_at = now() WHERE vehicle_type = p_vehicle;
  IF NOT FOUND THEN RAISE EXCEPTION 'Unknown vehicle type.' USING ERRCODE = '22023'; END IF;
  RETURN jsonb_build_object('ok', true);
END $$;
REVOKE ALL ON FUNCTION market_set_transport_rate(text, numeric, numeric, numeric, boolean) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION _mkt_transport_charge(p_vehicle text, p_road_km numeric) RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT round(greatest(r.min_charge, r.base_fee + r.per_km * p_road_km) / 10) * 10 FROM market_transport_rates r WHERE r.vehicle_type = p_vehicle
$$;
REVOKE ALL ON FUNCTION _mkt_transport_charge(text, numeric) FROM PUBLIC, anon, authenticated;

-- the estimate for every vehicle type, from this shop to the shopper's chosen place
CREATE OR REPLACE FUNCTION market_transport_estimates(p_seller_id uuid, p_lat numeric, p_lng numeric) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s market_seller_profiles; v_km numeric; v_road numeric;
BEGIN
  PERFORM _mkt_buyer();
  IF NOT _mkt_point_ok(p_lat, p_lng) THEN RAISE EXCEPTION 'Choose a place on the map first.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'P0404'; END IF;
  IF s.latitude IS NULL OR s.longitude IS NULL THEN RETURN jsonb_build_object('ok', true, 'available', false, 'reason', 'The shop has not set its place, so there is no estimate.'); END IF;
  v_km := round(_mkt_km_fine(s.latitude, s.longitude, p_lat, p_lng) * 2) / 2;          -- straight line, rounded to 0.5 km
  v_road := round(v_km * 1.3 * 2) / 2;                                                   -- labelled road estimate, rounded to 0.5 km
  RETURN jsonb_build_object('ok', true, 'available', true, 'straight_km', v_km, 'road_km_estimate', v_road, 'rates_confirmed', NOT EXISTS (SELECT 1 FROM market_transport_rates WHERE NOT confirmed),
    'items', (SELECT jsonb_object_agg(r.vehicle_type, _mkt_transport_charge(r.vehicle_type, v_road)) FROM market_transport_rates r));
END $$;
REVOKE ALL ON FUNCTION market_transport_estimates(uuid, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION market_transport_estimates(uuid, numeric, numeric) TO authenticated;
