-- phase59_network_logistics.sql   (Umova Supply Chain Network, Phase 4: delivery pricing and landed cost; quotes only)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read "BEFORE YOU RUN" first.
-- Blueprint: NETWORK_EXPANSION_PHASE1_AUDIT.md, Section 5 (5.3 to 5.8, 5.11, 5.12), tables in 7.x "Logistics and checkout", order in 7.11.
--
-- WHAT IT DOES
--   Delivery price is no longer something a seller types. It is worked out by the server from data that only a platform
--   administrator (role LOGISTICS, or SUPER) can change, using the phase57 administrator gate and audit log:
--     * vehicle categories (what each vehicle can carry),
--     * per-kilometre rates, EFFECTIVE-DATED and never edited in place (a change adds a new row and closes the old one),
--     * adjustments (remote area, heavy load, bulky load), PERCENT and FIXED,
--     * delivery policies (one-way or round trip, how many vehicles at most, how long a quote stays valid, whether an estimated
--       distance may be used when no real distance is known),
--     * road distances (a cache that a Supabase Edge Function or an administrator fills; the database cannot call a map provider).
--   network_quote_delivery(lines, method, destination) returns the whole picture: goods, delivery (vehicle, count, every adjustment
--   as its own line), what the buyer pays, the landed total, and when the quote expires. It stores the quote as a snapshot that only the
--   buyer can read back. The browser computes nothing.
--   Sellers choose only: whether they allow collection, a free-delivery threshold, and (per offer) the weight and volume of one selling unit.
--   Administrators can also give a product's weight and volume once, on the shared catalogue product.
--   * 6 new locked tables (RLS on, no policies, REVOKE ALL), 6 new columns, 22 new functions. Nothing earlier is replaced or changed.
--
-- WHAT IT DELIBERATELY DOES NOT DO (so nobody assumes it does)
--   * It does NOT change network_submit_order. Orders still use the seller-entered delivery_fee exactly as in phase56. Requiring a
--     stored quote on a delivery order (error P0414, blueprint 5.12 item 3) and storing the snapshot on the order belong to checkout
--     (phase60). Until then a quote is an estimate that nothing charges. THE APP DOES NOT SHOW BUYERS THESE QUOTES YET, so a buyer is
--     never shown two different delivery prices.
--   * No consolidated shipments (5.9, phase 4B), no multi-supplier quotes (one supplier per quote), no regions (rates are one set for
--     the whole country), no taxes or levies (the legal gate, D18: additional_charges is always an empty list), no network fee.
--   * Adjustment conditions OFF_HOURS, WAITING_TIME and TOLL_OR_FERRY are NOT supported (they need a delivery window, a recorded
--     shipment or route data that do not exist yet). The save function refuses them.
--   * No road-distance provider and no Edge Function. Distances come from the cache. The Edge Function would call
--     network_distance_origin and network_record_distance (service role only).
--   * No seed data. There are NO default rates, vehicles or policy: until an administrator enters them, delivery quotes answer
--     "not set up yet". (The figures in the blueprint's worked examples are illustrative, never proposed.)
--
-- DECISIONS BUILT IN (the owner's Sections 8 to 14 were not supplied, so these are DEFAULTS, flagged for the owner)
--   D5-distance   Estimated distance (straight line x road factor) is allowed ONLY if the current policy switches it on. Default OFF.
--   D16-consol.   Not applicable yet (quotes only).
--   D18-legal     Building is not gated, going live is: an owner-recorded legal review is still required (5.13). Nothing here records it.
--   Cache key     Coordinates rounded to 3 decimals (about 110 m) instead of a geohash: same effect, no extra function.
--   Rounding      Money is rounded half up to 2 decimals at: each goods line, each adjustment line, the trip subtotal, the per-unit figure.
--                 trip_cost = round2(subtotal) + sum of the rounded adjustment lines, so the lines shown always add up to the cent.
--
-- PRIVACY (blueprint 5.3: exact seller coordinates are never shown)
--   A quote returns the road distance rounded to 0.1 km, never any coordinate, address words, vehicle rate or the amount a supplier
--   bears when delivery is free. A buyer can still learn roughly how far a supplier is by asking for many destinations. This is
--   limited, not removed: 200 quotes per buyer per day, and the distance is rounded. It is listed as a known gap in Part C.
--
-- PERMISSIONS (existing keys only)
--   quote and read a quote ............. purchases.create | inventory.view
--   delivery settings (collection, free threshold) ... settings.manage
--   offer weight and volume ............ products.manage
--   administrator functions ............ LOGISTICS (and SUPER); product weight and volume: CATALOGUE or LOGISTICS (and SUPER)
--
-- ERROR CODES: 22023 bad input, 42501 not allowed / not found, P0411 offer not available. "Normal" situations (delivery not set up, no
--   distance known, load unknown, price problem) are returned as { ok: false, reason, message }, not raised.
--
-- BEFORE YOU RUN (staging only)
--   1. phase28, phase35, phase36_network.sql, phase55, phase56 and phase57 must already be on the database (this file stops if not).
--   2. Run this file once. Safe to run twice.
--   3. An administrator with role LOGISTICS (or SUPER) must then enter: at least one vehicle category, a rate for it, and a policy.
-- ROLLBACK: DROP the network_*_delivery*, network_admin_*logistics*/vehicle/rate/adjustment/policy/distance/product_load, network_quote_delivery,
--   network_get_delivery_quote, network_offer_load, network_set_offer_load, network_my_delivery_settings, network_set_delivery_settings,
--   network_distance_origin, network_record_distance functions and the _net_* helpers listed in the grants section; then DROP TABLE the 7 tables and
--   ALTER TABLE ... DROP COLUMN the 6 columns. Orders and offers are unaffected.

DO $$ BEGIN
  IF to_regprocedure('_net_admin(text[])') IS NULL OR to_regprocedure('_net_admin_audit(uuid,text,uuid,text,text,jsonb,jsonb,text)') IS NULL
     OR to_regclass('public.network_business_locations') IS NULL OR to_regclass('public.network_business_profiles') IS NULL
     OR to_regprocedure('_net_price_for(uuid,uuid,numeric,date)') IS NULL OR to_regprocedure('_net_today()') IS NULL
     OR to_regclass('public.network_products') IS NULL OR to_regprocedure('_net_norm(text)') IS NULL OR to_regprocedure('_net_connected(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'phase59 needs phase28, phase35, phase36_network.sql, phase55, phase56 and phase57 first.';
  END IF;
END $$;

-- ============================================================ tables ============================================================

CREATE TABLE IF NOT EXISTS network_vehicle_categories (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code          text NOT NULL UNIQUE CHECK (code ~ '^[A-Z0-9_]{2,30}$'),
  name          text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 60),
  description   text CHECK (description IS NULL OR length(description) <= 300),
  max_weight_kg numeric NOT NULL CHECK (max_weight_kg > 0),
  max_volume_m3 numeric NOT NULL CHECK (max_volume_m3 > 0),
  max_stops     integer NOT NULL DEFAULT 1 CHECK (max_stops >= 1),          -- used by consolidated shipments (phase 4B); not read by quotes
  is_active     boolean NOT NULL DEFAULT true,
  sort_order    integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS network_vehicle_rates (                           -- never edited in place: a change adds a row and closes the previous one
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_category_id uuid NOT NULL REFERENCES network_vehicle_categories(id),
  rate_per_km         numeric NOT NULL CHECK (rate_per_km >= 0),
  base_fee            numeric NOT NULL CHECK (base_fee >= 0),
  min_charge          numeric NOT NULL CHECK (min_charge >= 0),
  currency            text NOT NULL DEFAULT 'KES' CHECK (currency = 'KES'),
  effective_from      date NOT NULL,
  effective_to        date,
  superseded_by       uuid,                                                   -- a scheduled rate replaced before it started: kept for history, never used
  created_by          uuid,
  created_at          timestamptz NOT NULL DEFAULT now(),
  CHECK (effective_to IS NULL OR effective_to > effective_from OR superseded_by IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS network_vehicle_rates_cat_idx ON network_vehicle_rates (vehicle_category_id, effective_from);

CREATE TABLE IF NOT EXISTS network_delivery_adjustments (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code                    text NOT NULL UNIQUE CHECK (code ~ '^[A-Z0-9_]{2,30}$'),
  name                    text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 60),
  adjust_type             text NOT NULL CHECK (adjust_type IN ('PERCENT','FIXED')),
  amount                  numeric NOT NULL CHECK (amount >= 0 AND (adjust_type = 'FIXED' OR amount <= 100)),
  condition_type          text NOT NULL CHECK (condition_type IN ('REMOTE_AREA','HEAVY_LOAD','BULKY_LOAD')),
  condition_value         jsonb NOT NULL DEFAULT '{}',
  applies_to_category_id  uuid REFERENCES network_vehicle_categories(id),
  effective_from          date NOT NULL,
  effective_to            date,
  is_active               boolean NOT NULL DEFAULT true,
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  CHECK (effective_to IS NULL OR effective_to > effective_from)
);

CREATE TABLE IF NOT EXISTS network_delivery_policies (                      -- the policy in force on a date is the row with the latest effective_from not after it
  id                          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  effective_from              date NOT NULL UNIQUE,
  trip_mode                   text NOT NULL CHECK (trip_mode IN ('ONE_WAY_BILLED','ROUND_TRIP')),
  return_factor               numeric NOT NULL DEFAULT 1 CHECK (return_factor >= 0 AND return_factor <= 1),
  max_vehicles_per_order      integer NOT NULL CHECK (max_vehicles_per_order BETWEEN 1 AND 20),
  quote_validity_minutes      integer NOT NULL CHECK (quote_validity_minutes BETWEEN 5 AND 1440),
  default_pickup_allowed      boolean NOT NULL DEFAULT true,
  min_goods_value_for_delivery numeric CHECK (min_goods_value_for_delivery IS NULL OR min_goods_value_for_delivery >= 0),
  allow_estimate_fallback     boolean NOT NULL DEFAULT false,
  road_factor                 numeric NOT NULL DEFAULT 1.3 CHECK (road_factor BETWEEN 1 AND 3),
  max_distance_km             numeric NOT NULL DEFAULT 1500 CHECK (max_distance_km BETWEEN 1 AND 5000),
  created_by                  uuid,
  created_at                  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS network_distance_cache (
  key           text PRIMARY KEY,                                              -- 'olat,olng>dlat,dlng', each rounded to 3 decimals (about 110 m)
  road_km       numeric NOT NULL CHECK (road_km > 0 AND road_km <= 5000),
  duration_min  numeric CHECK (duration_min IS NULL OR duration_min >= 0),
  provider      text NOT NULL,
  source        text NOT NULL CHECK (source IN ('PROVIDER','ADMIN')),
  fetched_at    timestamptz NOT NULL DEFAULT now(),
  expires_at    timestamptz NOT NULL
);

CREATE TABLE IF NOT EXISTS network_delivery_quotes (                        -- a snapshot; a buyer can read back only their own
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  buyer_tenant      uuid NOT NULL,
  supplier_tenant   uuid NOT NULL,
  request_hash      text NOT NULL,
  snapshot          jsonb NOT NULL,                                           -- public part plus a "private" object (rate, policy, places, amount a supplier bears)
  landed_total      numeric NOT NULL,
  expires_at        timestamptz NOT NULL,
  created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS network_delivery_quotes_buyer_idx ON network_delivery_quotes (buyer_tenant, created_at DESC);
CREATE INDEX IF NOT EXISTS network_delivery_quotes_hash_idx ON network_delivery_quotes (buyer_tenant, request_hash);

-- weight and volume of ONE selling unit: on the shared product (default) and on the offer (the seller's override)
ALTER TABLE network_products ADD COLUMN IF NOT EXISTS unit_weight_kg  numeric CHECK (unit_weight_kg  IS NULL OR unit_weight_kg  > 0);
ALTER TABLE network_products ADD COLUMN IF NOT EXISTS unit_volume_m3  numeric CHECK (unit_volume_m3  IS NULL OR unit_volume_m3  > 0);
ALTER TABLE network_offers   ADD COLUMN IF NOT EXISTS unit_weight_kg  numeric CHECK (unit_weight_kg  IS NULL OR unit_weight_kg  > 0);
ALTER TABLE network_offers   ADD COLUMN IF NOT EXISTS unit_volume_m3  numeric CHECK (unit_volume_m3  IS NULL OR unit_volume_m3  > 0);
-- what the seller chooses about delivery (NULL collection = the platform default)
ALTER TABLE network_business_profiles ADD COLUMN IF NOT EXISTS collection_allowed boolean;
ALTER TABLE network_business_profiles ADD COLUMN IF NOT EXISTS free_delivery_threshold numeric CHECK (free_delivery_threshold IS NULL OR free_delivery_threshold > 0);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['network_vehicle_categories','network_vehicle_rates','network_delivery_adjustments','network_delivery_policies','network_distance_cache','network_delivery_quotes'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;

-- two live (not superseded) rates for one vehicle category can never cover the same day
CREATE OR REPLACE FUNCTION _net_rate_overlap_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.superseded_by IS NULL AND EXISTS (
       SELECT 1 FROM network_vehicle_rates r
       WHERE r.vehicle_category_id = NEW.vehicle_category_id AND r.superseded_by IS NULL AND r.id <> NEW.id
         AND daterange(r.effective_from, coalesce(r.effective_to, 'infinity'::date), '[)') && daterange(NEW.effective_from, coalesce(NEW.effective_to, 'infinity'::date), '[)')) THEN
    RAISE EXCEPTION 'Two rates for the same vehicle cannot cover the same day.' USING ERRCODE = '22023';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS network_vehicle_rates_no_overlap ON network_vehicle_rates;
CREATE TRIGGER network_vehicle_rates_no_overlap BEFORE INSERT OR UPDATE ON network_vehicle_rates FOR EACH ROW EXECUTE FUNCTION _net_rate_overlap_guard();

-- ============================================================ internal helpers (not callable from the API) ============================================================

CREATE OR REPLACE FUNCTION _net_geo_key(p_olat numeric, p_olng numeric, p_dlat numeric, p_dlng numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT round(p_olat, 3)::text || ',' || round(p_olng, 3)::text || '>' || round(p_dlat, 3)::text || ',' || round(p_dlng, 3)::text
$$;

CREATE OR REPLACE FUNCTION _net_haversine_km(p_lat1 numeric, p_lng1 numeric, p_lat2 numeric, p_lng2 numeric) RETURNS numeric
LANGUAGE sql IMMUTABLE AS $$
  SELECT (2 * 6371.0088 * asin(least(1, sqrt(
    power(sin(radians((p_lat2 - p_lat1)::float8) / 2), 2)
    + cos(radians(p_lat1::float8)) * cos(radians(p_lat2::float8)) * power(sin(radians((p_lng2 - p_lng1)::float8) / 2), 2)))))::numeric
$$;

CREATE OR REPLACE FUNCTION _net_policy_on(p_on date) RETURNS network_delivery_policies
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT p FROM network_delivery_policies p WHERE p.effective_from <= p_on ORDER BY p.effective_from DESC LIMIT 1
$$;

-- where a supplier sends goods from: their main place if it is a dispatch point, otherwise the oldest dispatch point
CREATE OR REPLACE FUNCTION _net_dispatch_location(p_supplier uuid) RETURNS network_business_locations
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT l FROM network_business_locations l WHERE l.tenant_id = p_supplier AND l.is_active AND l.is_dispatch_point ORDER BY l.is_default DESC, l.created_at, l.id LIMIT 1
$$;

-- the distance to use, or NULL when none is known. Returns road_km and where it came from (PROVIDER | ADMIN | ESTIMATE).
CREATE OR REPLACE FUNCTION _net_distance(p_olat numeric, p_olng numeric, p_dlat numeric, p_dlng numeric, p_allow_estimate boolean, p_road_factor numeric,
                                         OUT road_km numeric, OUT source text) RETURNS record
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  SELECT c.road_km, c.source INTO road_km, source FROM network_distance_cache c WHERE c.key = _net_geo_key(p_olat, p_olng, p_dlat, p_dlng) AND c.expires_at > now();
  IF road_km IS NULL AND p_allow_estimate THEN
    road_km := round(_net_haversine_km(p_olat, p_olng, p_dlat, p_dlng) * p_road_factor, 2); source := 'ESTIMATE';
  END IF;
  IF road_km IS NULL THEN source := NULL; END IF;
END $$;

-- the part of a stored snapshot a buyer may see
CREATE OR REPLACE FUNCTION _net_quote_public(q network_delivery_quotes) RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT (q.snapshot - 'private') || jsonb_build_object('ok', true, 'quote_id', q.id, 'expires_at', q.expires_at, 'expired', q.expires_at <= now())
$$;

-- ============================================================ seller side: delivery choices, offer weight and volume ============================================================

CREATE OR REPLACE FUNCTION network_my_delivery_settings() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; p network_business_profiles; v_pol network_delivery_policies; v_loc network_business_locations;
BEGIN
  PERFORM pos_require('settings.manage', 'products.manage', 'sales.view');
  v_me := _net_me();
  SELECT * INTO p FROM network_business_profiles WHERE tenant_id = v_me;
  v_pol := _net_policy_on(_net_today());
  v_loc := _net_dispatch_location(v_me);
  RETURN jsonb_build_object('collection_allowed', p.collection_allowed,
    'collection_allowed_effective', coalesce(p.collection_allowed, v_pol.default_pickup_allowed, true),
    'free_delivery_threshold', p.free_delivery_threshold, 'has_dispatch_point', v_loc.id IS NOT NULL,
    'delivery_priced_by_platform', v_pol.id IS NOT NULL);
END $$;

-- every argument replaces the stored value: NULL collection = "use the platform default", NULL threshold = "no free delivery"
CREATE OR REPLACE FUNCTION network_set_delivery_settings(p_collection_allowed boolean, p_free_delivery_threshold numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  IF p_free_delivery_threshold IS NOT NULL AND (p_free_delivery_threshold <= 0 OR p_free_delivery_threshold > 100000000) THEN
    RAISE EXCEPTION 'The free-delivery amount must be more than zero.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO network_business_profiles (tenant_id, display_name, collection_allowed, free_delivery_threshold)
  SELECT t.id, left(btrim(t.business_name), 80), p_collection_allowed, round(p_free_delivery_threshold, 2) FROM pos_tenants t
  WHERE t.id = v_me AND length(btrim(coalesce(t.business_name, ''))) >= 2
  ON CONFLICT (tenant_id) DO UPDATE SET collection_allowed = EXCLUDED.collection_allowed, free_delivery_threshold = EXCLUDED.free_delivery_threshold, updated_at = now();
  PERFORM _net_audit(v_me, 'NETWORK_DELIVERY_SETTINGS_SAVED', 'network_business_profiles', v_me, NULL);
  RETURN network_my_delivery_settings();
END $$;

-- the weight and volume of ONE selling unit of one of MY offers: what I entered, what the shared product says, and what a quote will use
CREATE OR REPLACE FUNCTION network_offer_load(p_offer_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o network_offers; np network_products;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  SELECT * INTO o FROM network_offers WHERE id = p_offer_id AND tenant_id = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Offer not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO np FROM network_products WHERE id = o.network_product_id;
  RETURN jsonb_build_object('offer_weight_kg', o.unit_weight_kg, 'offer_volume_m3', o.unit_volume_m3,
    'product_weight_kg', np.unit_weight_kg, 'product_volume_m3', np.unit_volume_m3,
    'weight_kg', coalesce(o.unit_weight_kg, np.unit_weight_kg), 'volume_m3', coalesce(o.unit_volume_m3, np.unit_volume_m3));
END $$;

-- every argument replaces the stored value; NULL removes my override (the shared product's value, if any, is then used)
CREATE OR REPLACE FUNCTION network_set_offer_load(p_offer_id uuid, p_weight_kg numeric, p_volume_m3 numeric) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  IF (p_weight_kg IS NOT NULL AND (p_weight_kg <= 0 OR p_weight_kg > 100000)) OR (p_volume_m3 IS NOT NULL AND (p_volume_m3 <= 0 OR p_volume_m3 > 1000)) THEN
    RAISE EXCEPTION 'Weight and volume must be more than zero (up to 100,000 kg and 1,000 cubic metres).' USING ERRCODE = '22023';
  END IF;
  PERFORM 1 FROM network_offers WHERE id = p_offer_id AND tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Offer not found.' USING ERRCODE = '42501'; END IF;
  UPDATE network_offers SET unit_weight_kg = round(p_weight_kg, 4), unit_volume_m3 = round(p_volume_m3, 6), updated_at = now() WHERE id = p_offer_id;
  PERFORM _net_audit(v_me, 'NETWORK_OFFER_LOAD_SAVED', 'network_offers', p_offer_id, NULL);
  RETURN network_offer_load(p_offer_id);
END $$;

-- ============================================================ the delivery quote ============================================================

CREATE OR REPLACE FUNCTION network_quote_delivery(
  p_lines jsonb, p_method text DEFAULT 'DELIVERY', p_dest_location_id uuid DEFAULT NULL, p_dest_lat numeric DEFAULT NULL, p_dest_lng numeric DEFAULT NULL,
  p_dest_county text DEFAULT NULL, p_dest_town text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_me uuid; v_today date := _net_today(); v_method text := upper(coalesce(p_method, 'DELIVERY'));
  l record; o network_offers; pr network_price_quote; e jsonb;
  v_supplier uuid; v_lines jsonb := '[]'::jsonb; v_problems jsonb := '[]'::jsonb; v_missing jsonb := '[]'::jsonb;
  v_goods numeric := 0; v_units numeric := 0; v_gl numeric; v_w numeric := 0; v_v numeric := 0; v_lw numeric; v_lv numeric; v_count integer := 0;
  prof network_business_profiles; pol network_delivery_policies; v_collect boolean;
  v_dest network_business_locations; v_orig network_business_locations; v_dlat numeric; v_dlng numeric; v_county text; v_town text;
  v_km numeric; v_src text; d record;
  c record; r network_vehicle_rates; n integer; v_k numeric; v_sub numeric; v_pct_lines jsonb; v_fix_lines jsonb; v_adj_lines jsonb; v_trip numeric;
  a network_delivery_adjustments; v_match boolean; v_line numeric; v_extra numeric;
  v_best jsonb := NULL; v_cost numeric; v_feasible integer := 0; v_ncat integer := 0; v_cat_rated integer := 0;
  v_gross numeric; v_charged numeric; v_borne numeric; v_free boolean := false; v_landed numeric; v_snap jsonb; v_hash text; v_row network_delivery_quotes; v_dailycount integer;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  IF v_method NOT IN ('DELIVERY','COLLECTION') THEN RAISE EXCEPTION 'The method must be DELIVERY or COLLECTION.' USING ERRCODE = '22023'; END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'Send between 1 and 30 lines.' USING ERRCODE = '22023'; END IF;
  FOR e IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
    IF jsonb_typeof(e) <> 'object' OR coalesce(e ->> 'offer_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       OR coalesce(e ->> 'qty', '') !~ '^[0-9]{1,9}(\.[0-9]{1,4})?$' OR (e ->> 'qty')::numeric <= 0 THEN
      RAISE EXCEPTION 'Each line needs an offer and a quantity above zero.' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  -- price every line with the one pricing rule (the same one search, compare and orders use)
  FOR l IN SELECT (x ->> 'offer_id')::uuid AS offer_id, sum((x ->> 'qty')::numeric) AS qty FROM jsonb_array_elements(p_lines) x GROUP BY 1 ORDER BY 1 LOOP
    SELECT x.* INTO o FROM network_offers x JOIN pos_tenants t ON t.id = x.tenant_id AND t.status = 'approved'
      JOIN lb_products p ON p.id = x.product_id AND p.tenant_id = x.tenant_id AND p.is_active::text = 'active'
     WHERE x.id = l.offer_id AND x.status = 'ACTIVE' AND x.tenant_id <> v_me;
    IF NOT FOUND THEN RAISE EXCEPTION 'This offer is no longer available.' USING ERRCODE = 'P0411'; END IF;
    IF v_supplier IS NULL THEN v_supplier := o.tenant_id;
    ELSIF v_supplier <> o.tenant_id THEN RAISE EXCEPTION 'A delivery quote covers one supplier at a time.' USING ERRCODE = '22023'; END IF;
    IF NOT (o.accept_new_buyers OR _net_connected(v_me, o.tenant_id)) THEN RAISE EXCEPTION 'This supplier only sells to businesses they are connected with.' USING ERRCODE = 'P0411'; END IF;
    pr := _net_price_for(o.id, v_me, l.qty, v_today);
    v_count := v_count + 1;
    IF pr.problem IS NOT NULL THEN
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('offer_id', o.id, 'problem', pr.problem, 'qty_needed', pr.qty_needed));
      CONTINUE;
    ELSIF pr.unit_price IS NULL THEN
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('offer_id', o.id, 'problem', 'PRICE_ON_REQUEST', 'qty_needed', NULL));
      CONTINUE;
    END IF;
    v_gl := round(pr.unit_price * l.qty, 2);
    v_goods := v_goods + v_gl; v_units := v_units + l.qty;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('offer_id', o.id, 'quantity', l.qty, 'unit_price', pr.unit_price, 'line_total', v_gl, 'price_source', pr.source, 'tier_min_qty', pr.tier_min_qty));
    SELECT coalesce(o.unit_weight_kg, np.unit_weight_kg), coalesce(o.unit_volume_m3, np.unit_volume_m3) INTO v_lw, v_lv
    FROM (SELECT 1) s LEFT JOIN network_products np ON np.id = o.network_product_id;
    IF v_lw IS NULL OR v_lv IS NULL THEN v_missing := v_missing || jsonb_build_array(o.id); ELSE v_w := v_w + v_lw * l.qty; v_v := v_v + v_lv * l.qty; END IF;
  END LOOP;

  IF jsonb_array_length(v_problems) > 0 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'PRICE_PROBLEM', 'lines', v_problems,
      'message', 'Some items cannot be priced at this quantity yet. Fix the quantity, or ask the supplier for a price.');
  END IF;

  SELECT * INTO prof FROM network_business_profiles WHERE tenant_id = v_supplier;
  pol := _net_policy_on(v_today);

  IF v_method = 'COLLECTION' THEN
    v_collect := coalesce(prof.collection_allowed, pol.default_pickup_allowed, true);
    IF NOT v_collect THEN RETURN jsonb_build_object('ok', false, 'reason', 'COLLECTION_NOT_ALLOWED', 'message', 'This supplier does not allow collection. Ask for delivery.'); END IF;
    RETURN jsonb_build_object('ok', true, 'quote_id', NULL, 'method', 'COLLECTION', 'lines', v_lines, 'goods_total', v_goods, 'delivery_charged', 0, 'delivery_free_reason', 'COLLECTION',
      'additional_charges', '[]'::jsonb, 'landed_total', v_goods, 'unit_count', v_units, 'landed_per_unit', round(v_goods / v_units, 2));
  END IF;

  -- delivery: everything the price needs must be known; otherwise say what is missing, never guess
  IF pol.id IS NULL OR NOT EXISTS (SELECT 1 FROM network_vehicle_categories vc JOIN network_vehicle_rates vr ON vr.vehicle_category_id = vc.id AND vr.superseded_by IS NULL
       AND vr.effective_from <= v_today AND (vr.effective_to IS NULL OR v_today < vr.effective_to) WHERE vc.is_active) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'NOT_SET_UP', 'message', 'Delivery pricing is not set up yet. You can ask for collection.');
  END IF;
  IF pol.min_goods_value_for_delivery IS NOT NULL AND v_goods < pol.min_goods_value_for_delivery THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'BELOW_MIN_GOODS', 'min_goods_value', pol.min_goods_value_for_delivery, 'message', 'Delivery needs goods worth at least KES ' || to_char(pol.min_goods_value_for_delivery, 'FM999,999,999,990.00') || '.');
  END IF;
  IF p_dest_location_id IS NOT NULL THEN
    SELECT * INTO v_dest FROM network_business_locations WHERE id = p_dest_location_id AND tenant_id = v_me AND is_active;
    IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
    v_dlat := v_dest.latitude; v_dlng := v_dest.longitude; v_county := v_dest.county; v_town := v_dest.town;
  ELSE
    IF p_dest_lat IS NULL OR p_dest_lng IS NULL OR p_dest_lat NOT BETWEEN -90 AND 90 OR p_dest_lng NOT BETWEEN -180 AND 180 THEN
      RAISE EXCEPTION 'Choose where to deliver: one of your places, or a pin on the map.' USING ERRCODE = '22023';
    END IF;
    v_dlat := round(p_dest_lat, 6); v_dlng := round(p_dest_lng, 6);
    v_county := nullif(left(btrim(coalesce(p_dest_county, '')), 60), ''); v_town := nullif(left(btrim(coalesce(p_dest_town, '')), 60), '');
  END IF;
  v_orig := _net_dispatch_location(v_supplier);
  IF v_orig.id IS NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'SELLER_NO_DISPATCH_POINT', 'message', 'This supplier has not said where they send goods from yet.'); END IF;
  IF jsonb_array_length(v_missing) > 0 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'LOAD_UNKNOWN', 'lines', v_missing, 'message', 'Delivery cannot be priced yet: the supplier has not given the weight and size of ' || CASE WHEN jsonb_array_length(v_missing) = 1 THEN 'one item.' ELSE jsonb_array_length(v_missing)::text || ' items.' END);
  END IF;
  d := _net_distance(v_orig.latitude, v_orig.longitude, v_dlat, v_dlng, pol.allow_estimate_fallback, pol.road_factor);
  v_km := d.road_km; v_src := d.source;
  IF v_km IS NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'DISTANCE_UNAVAILABLE', 'message', 'The delivery price is not available right now. Please try again later.'); END IF;
  IF v_km <= 0 OR v_km > pol.max_distance_km THEN RETURN jsonb_build_object('ok', false, 'reason', 'DISTANCE_NOT_SERVED', 'message', 'Delivery is not available to this place.'); END IF;

  -- vehicle choice (5.8 steps 4 to 6): the cheapest category that can carry the load within the vehicle limit; on a tie the smaller vehicle
  v_k := v_km * CASE WHEN pol.trip_mode = 'ROUND_TRIP' THEN 1 + pol.return_factor ELSE 1 END;
  FOR c IN SELECT vc.* FROM network_vehicle_categories vc WHERE vc.is_active ORDER BY vc.max_weight_kg, vc.max_volume_m3, vc.code LOOP
    SELECT * INTO r FROM network_vehicle_rates vr WHERE vr.vehicle_category_id = c.id AND vr.superseded_by IS NULL AND vr.effective_from <= v_today AND (vr.effective_to IS NULL OR v_today < vr.effective_to);
    IF NOT FOUND THEN CONTINUE; END IF;
    v_ncat := v_ncat + 1;
    n := ceil(greatest(v_w / c.max_weight_kg, v_v / c.max_volume_m3));
    IF n < 1 THEN n := 1; END IF;
    IF n > pol.max_vehicles_per_order THEN CONTINUE; END IF;
    v_feasible := v_feasible + 1;
    v_sub := round(greatest(r.min_charge, r.base_fee + r.rate_per_km * v_k), 2);
    v_adj_lines := '[]'::jsonb; v_trip := v_sub;
    FOR a IN SELECT * FROM network_delivery_adjustments x WHERE x.is_active AND x.effective_from <= v_today AND (x.effective_to IS NULL OR v_today < x.effective_to)
                AND (x.applies_to_category_id IS NULL OR x.applies_to_category_id = c.id) ORDER BY x.code LOOP
      v_match := CASE a.condition_type
        WHEN 'REMOTE_AREA' THEN (v_county IS NOT NULL AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(a.condition_value -> 'counties', '[]'::jsonb)) z WHERE _net_norm(z) = _net_norm(v_county)))
                             OR (v_town IS NOT NULL AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(a.condition_value -> 'towns', '[]'::jsonb)) z WHERE _net_norm(z) = _net_norm(v_town)))
        WHEN 'HEAVY_LOAD' THEN v_w / (n * c.max_weight_kg) >= (a.condition_value ->> 'threshold')::numeric
        WHEN 'BULKY_LOAD' THEN v_v / (n * c.max_volume_m3) >= (a.condition_value ->> 'threshold')::numeric
        ELSE false END;
      IF NOT coalesce(v_match, false) THEN CONTINUE; END IF;
      v_line := CASE a.adjust_type WHEN 'PERCENT' THEN round(v_sub * a.amount / 100, 2) ELSE round(a.amount, 2) END;
      v_trip := v_trip + v_line;
      v_adj_lines := v_adj_lines || jsonb_build_array(jsonb_build_object('code', a.code, 'label', a.name, 'type', a.adjust_type, 'rate', a.amount, 'amount', v_line, 'id', a.id));
    END LOOP;
    v_cost := n * v_trip;
    IF v_best IS NULL OR v_cost < (v_best ->> 'gross')::numeric THEN   -- categories are visited smallest first, so a tie keeps the smaller vehicle
      v_best := jsonb_build_object('category_id', c.id, 'code', c.code, 'name', c.name, 'count', n, 'trip_subtotal', v_sub, 'adjustments', v_adj_lines, 'trip_cost', v_trip, 'gross', v_cost, 'rate_id', r.id);
    END IF;
  END LOOP;
  IF v_best IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'LOAD_TOO_BIG', 'message', 'This load needs more vehicles than one order allows. Split the order.');
  END IF;

  -- free delivery (5.8 step 7): the supplier bears it; the buyer is shown "free", never the amount
  v_gross := (v_best ->> 'gross')::numeric;
  IF prof.free_delivery_threshold IS NOT NULL AND v_goods >= prof.free_delivery_threshold THEN v_free := true; v_charged := 0; v_borne := v_gross; ELSE v_charged := v_gross; v_borne := 0; END IF;
  v_landed := v_goods + v_charged;

  v_snap := jsonb_build_object('method', 'DELIVERY', 'lines', v_lines, 'goods_total', v_goods,
    'load', jsonb_build_object('kg', round(v_w, 3), 'm3', round(v_v, 4)),
    'distance', jsonb_build_object('km', round(v_km, 1), 'source', v_src, 'estimated', v_src = 'ESTIMATE'),
    'vehicle', jsonb_build_object('code', v_best ->> 'code', 'name', v_best ->> 'name', 'count', (v_best ->> 'count')::int),
    'delivery', CASE WHEN v_free THEN jsonb_build_object('vehicle_count', (v_best ->> 'count')::int, 'lines', '[]'::jsonb)   -- free for the buyer: what it costs the supplier is not shown in any form
      ELSE jsonb_build_object('per_vehicle', (v_best ->> 'trip_cost')::numeric, 'vehicle_count', (v_best ->> 'count')::int, 'gross', v_gross,
      'lines', jsonb_build_array(jsonb_build_object('label', 'Delivery by ' || (v_best ->> 'name'), 'amount', (v_best ->> 'trip_subtotal')::numeric))
               || coalesce((SELECT jsonb_agg(jsonb_build_object('label', z ->> 'label', 'amount', (z ->> 'amount')::numeric)) FROM jsonb_array_elements(v_best -> 'adjustments') z), '[]'::jsonb)) END,
    'delivery_charged', v_charged, 'delivery_free_reason', CASE WHEN v_free THEN 'SUPPLIER_PAYS' ELSE NULL END,
    'additional_charges', '[]'::jsonb, 'landed_total', v_landed, 'unit_count', v_units, 'landed_per_unit', round(v_landed / v_units, 2),
    'validity_minutes', pol.quote_validity_minutes,
    'private', jsonb_build_object('rate_id', v_best ->> 'rate_id', 'policy_id', pol.id, 'category_id', v_best ->> 'category_id', 'origin_location_id', v_orig.id,
      'dest_location_id', p_dest_location_id, 'adjustment_ids', (SELECT coalesce(jsonb_agg(z -> 'id'), '[]'::jsonb) FROM jsonb_array_elements(v_best -> 'adjustments') z),
      'delivery_borne_by_supplier', v_borne, 'road_km', v_km, 'dest_lat', v_dlat, 'dest_lng', v_dlng, 'dest_county', v_county, 'dest_town', v_town));
  v_hash := md5(jsonb_build_array(v_me, v_supplier, v_snap - 'validity_minutes', round(v_dlat, 3), round(v_dlng, 3), v_county, v_town)::text);

  -- the same question asked again while a quote is still valid gives the same quote (repeatable, and no clutter)
  SELECT * INTO v_row FROM network_delivery_quotes q WHERE q.buyer_tenant = v_me AND q.request_hash = v_hash AND q.expires_at > now() ORDER BY q.created_at DESC LIMIT 1;
  IF FOUND THEN RETURN _net_quote_public(v_row); END IF;
  SELECT count(*) INTO v_dailycount FROM network_delivery_quotes q WHERE q.buyer_tenant = v_me AND q.created_at > now() - interval '24 hours';
  IF v_dailycount >= 200 THEN RAISE EXCEPTION 'Too many delivery quotes today. Please try again tomorrow.' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_delivery_quotes (buyer_tenant, supplier_tenant, request_hash, snapshot, landed_total, expires_at)
  VALUES (v_me, v_supplier, v_hash, v_snap, v_landed, now() + make_interval(mins => pol.quote_validity_minutes)) RETURNING * INTO v_row;
  RETURN _net_quote_public(v_row);
END $$;

-- read back MY quote (never anyone else's; a missing quote and someone else's look the same)
CREATE OR REPLACE FUNCTION network_get_delivery_quote(p_quote_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; q network_delivery_quotes;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  SELECT * INTO q FROM network_delivery_quotes WHERE id = p_quote_id AND buyer_tenant = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Quote not found.' USING ERRCODE = '42501'; END IF;
  RETURN _net_quote_public(q);
END $$;

-- ============================================================ administrators (LOGISTICS, or SUPER) ============================================================

CREATE OR REPLACE FUNCTION network_admin_logistics() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM _net_admin(ARRAY['LOGISTICS']);
  RETURN jsonb_build_object(
    'categories', coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.sort_order, c.code) FROM network_vehicle_categories c), '[]'::jsonb),
    'rates', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'category', c.code, 'rate_per_km', r.rate_per_km, 'base_fee', r.base_fee, 'min_charge', r.min_charge,
        'effective_from', r.effective_from, 'effective_to', r.effective_to) ORDER BY c.code, r.effective_from)
      FROM network_vehicle_rates r JOIN network_vehicle_categories c ON c.id = r.vehicle_category_id WHERE r.superseded_by IS NULL), '[]'::jsonb),
    'adjustments', coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.code) FROM network_delivery_adjustments a), '[]'::jsonb),
    'policies', coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.effective_from DESC) FROM (SELECT * FROM network_delivery_policies ORDER BY effective_from DESC LIMIT 10) p), '[]'::jsonb),
    'distances_known', (SELECT count(*) FROM network_distance_cache WHERE expires_at > now()));
END $$;

-- add or change a vehicle category (there is no delete: a category that quotes may refer to is only switched off)
CREATE OR REPLACE FUNCTION network_admin_save_vehicle_category(p_id uuid, p_code text, p_name text, p_description text, p_max_weight_kg numeric, p_max_volume_m3 numeric,
                                                               p_max_stops integer, p_is_active boolean, p_sort_order integer, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_before jsonb; v_after jsonb; v_id uuid := p_id; v_code text := upper(btrim(coalesce(p_code, '')));
BEGIN
  v_admin := _net_admin(ARRAY['LOGISTICS']);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF v_code !~ '^[A-Z0-9_]{2,30}$' THEN RAISE EXCEPTION 'The code must be 2 to 30 capital letters, digits or underscores.' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_name, ''))) NOT BETWEEN 2 AND 60 THEN RAISE EXCEPTION 'Give the vehicle a name.' USING ERRCODE = '22023'; END IF;
  IF p_max_weight_kg IS NULL OR p_max_weight_kg <= 0 OR p_max_volume_m3 IS NULL OR p_max_volume_m3 <= 0 THEN RAISE EXCEPTION 'Maximum weight and volume must be more than zero.' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_max_stops, 1) < 1 OR p_is_active IS NULL THEN RAISE EXCEPTION 'Check the stops and the active setting.' USING ERRCODE = '22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('net_logistics', 0));
  IF p_id IS NULL THEN
    IF EXISTS (SELECT 1 FROM network_vehicle_categories WHERE code = v_code) THEN RAISE EXCEPTION 'That code is already used.' USING ERRCODE = '22023'; END IF;
    INSERT INTO network_vehicle_categories (code, name, description, max_weight_kg, max_volume_m3, max_stops, is_active, sort_order)
    VALUES (v_code, btrim(p_name), nullif(btrim(p_description), ''), p_max_weight_kg, p_max_volume_m3, coalesce(p_max_stops, 1), p_is_active, coalesce(p_sort_order, 0)) RETURNING id INTO v_id;
  ELSE
    SELECT to_jsonb(c) INTO v_before FROM network_vehicle_categories c WHERE c.id = p_id FOR UPDATE;
    IF v_before IS NULL THEN RAISE EXCEPTION 'Vehicle category not found.' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM network_vehicle_categories WHERE code = v_code AND id <> p_id) THEN RAISE EXCEPTION 'That code is already used.' USING ERRCODE = '22023'; END IF;
    UPDATE network_vehicle_categories SET code = v_code, name = btrim(p_name), description = nullif(btrim(p_description), ''), max_weight_kg = p_max_weight_kg, max_volume_m3 = p_max_volume_m3,
      max_stops = coalesce(p_max_stops, 1), is_active = p_is_active, sort_order = coalesce(p_sort_order, 0), updated_at = now() WHERE id = p_id;
  END IF;
  SELECT to_jsonb(c) INTO v_after FROM network_vehicle_categories c WHERE c.id = v_id;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_VEHICLE_CATEGORY_SAVED', NULL, 'network_vehicle_categories', v_id::text, v_before, v_after, btrim(p_reason));
  RETURN v_after;
END $$;

-- A new rate for a vehicle. It starts today or later and never edits an old row: the row in force before it is closed on its start date,
-- and a scheduled rate that has not started yet is marked as replaced (kept for history, never used).
CREATE OR REPLACE FUNCTION network_admin_save_rate(p_category uuid, p_rate_per_km numeric, p_base_fee numeric, p_min_charge numeric, p_effective_from date, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_today date := _net_today(); v_new uuid := gen_random_uuid(); v_before jsonb; v_after jsonb;
BEGIN
  v_admin := _net_admin(ARRAY['LOGISTICS']);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF p_rate_per_km IS NULL OR p_base_fee IS NULL OR p_min_charge IS NULL OR p_rate_per_km < 0 OR p_base_fee < 0 OR p_min_charge < 0
     OR p_rate_per_km > 100000 OR p_base_fee > 100000000 OR p_min_charge > 100000000 THEN RAISE EXCEPTION 'The rate, base fee and minimum charge must be zero or more.' USING ERRCODE = '22023'; END IF;
  IF p_effective_from IS NULL OR p_effective_from < v_today THEN RAISE EXCEPTION 'A new rate cannot start in the past.' USING ERRCODE = '22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('net_logistics', 0));
  PERFORM 1 FROM network_vehicle_categories WHERE id = p_category FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Vehicle category not found.' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM network_vehicle_rates r WHERE r.vehicle_category_id = p_category AND r.superseded_by IS NULL AND r.effective_from >= p_effective_from AND r.effective_from <= v_today) THEN
    RAISE EXCEPTION 'A rate that is already in force starts on or after that date. Choose a later date.' USING ERRCODE = '22023';
  END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.effective_from), '[]'::jsonb) INTO v_before FROM network_vehicle_rates r WHERE r.vehicle_category_id = p_category AND r.superseded_by IS NULL;
  UPDATE network_vehicle_rates SET superseded_by = v_new, effective_to = effective_from
   WHERE vehicle_category_id = p_category AND superseded_by IS NULL AND effective_from >= p_effective_from;           -- scheduled, not yet started
  UPDATE network_vehicle_rates SET effective_to = p_effective_from   -- the row just before the new one runs up to it (also when a replaced scheduled rate had ended it earlier: no gap)
   WHERE id = (SELECT x.id FROM network_vehicle_rates x WHERE x.vehicle_category_id = p_category AND x.superseded_by IS NULL AND x.effective_from < p_effective_from ORDER BY x.effective_from DESC LIMIT 1);
  INSERT INTO network_vehicle_rates (id, vehicle_category_id, rate_per_km, base_fee, min_charge, effective_from, created_by)
  VALUES (v_new, p_category, round(p_rate_per_km, 4), round(p_base_fee, 2), round(p_min_charge, 2), p_effective_from, v_admin);
  SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.effective_from), '[]'::jsonb) INTO v_after FROM network_vehicle_rates r WHERE r.vehicle_category_id = p_category AND r.superseded_by IS NULL;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_RATE_SAVED', NULL, 'network_vehicle_rates', v_new::text, v_before, v_after, btrim(p_reason));
  RETURN (SELECT to_jsonb(r) FROM network_vehicle_rates r WHERE r.id = v_new);
END $$;

CREATE OR REPLACE FUNCTION network_admin_save_adjustment(p_id uuid, p_code text, p_name text, p_adjust_type text, p_amount numeric, p_condition_type text, p_condition_value jsonb,
                                                         p_category uuid, p_effective_from date, p_effective_to date, p_is_active boolean, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_before jsonb; v_after jsonb; v_id uuid := p_id; v_code text := upper(btrim(coalesce(p_code, ''))); v_type text := upper(coalesce(p_adjust_type, '')); v_cond text := upper(coalesce(p_condition_type, ''));
        v_thr numeric; v_cv jsonb := coalesce(p_condition_value, '{}'::jsonb); v_from date := coalesce(p_effective_from, _net_today()); z text;
BEGIN
  v_admin := _net_admin(ARRAY['LOGISTICS']);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF v_code !~ '^[A-Z0-9_]{2,30}$' THEN RAISE EXCEPTION 'The code must be 2 to 30 capital letters, digits or underscores.' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_name, ''))) NOT BETWEEN 2 AND 60 THEN RAISE EXCEPTION 'Give the adjustment a name.' USING ERRCODE = '22023'; END IF;
  IF v_type NOT IN ('PERCENT','FIXED') THEN RAISE EXCEPTION 'The type must be PERCENT or FIXED.' USING ERRCODE = '22023'; END IF;
  IF p_amount IS NULL OR p_amount < 0 OR (v_type = 'PERCENT' AND p_amount > 100) OR p_amount > 100000000 THEN RAISE EXCEPTION 'A percentage must be between 0 and 100; a fixed amount must be zero or more.' USING ERRCODE = '22023'; END IF;
  IF v_cond NOT IN ('REMOTE_AREA','HEAVY_LOAD','BULKY_LOAD') THEN
    RAISE EXCEPTION 'This condition is not supported yet. Use REMOTE_AREA, HEAVY_LOAD or BULKY_LOAD.' USING ERRCODE = '22023';
  END IF;
  IF jsonb_typeof(v_cv) <> 'object' THEN RAISE EXCEPTION 'The condition must be an object.' USING ERRCODE = '22023'; END IF;
  IF v_cond = 'REMOTE_AREA' THEN
    IF (jsonb_typeof(v_cv -> 'counties') IS DISTINCT FROM 'array' AND jsonb_typeof(v_cv -> 'towns') IS DISTINCT FROM 'array')
       OR jsonb_array_length(coalesce(v_cv -> 'counties', '[]'::jsonb)) + jsonb_array_length(coalesce(v_cv -> 'towns', '[]'::jsonb)) NOT BETWEEN 1 AND 200 THEN
      RAISE EXCEPTION 'List the counties or towns that count as remote (1 to 200 names).' USING ERRCODE = '22023';
    END IF;
    FOR z IN SELECT jsonb_array_elements(coalesce(v_cv -> 'counties', '[]'::jsonb))::text || '' UNION ALL SELECT jsonb_array_elements(coalesce(v_cv -> 'towns', '[]'::jsonb))::text LOOP
      IF z !~ '^"[^"\\]{1,60}"$' THEN RAISE EXCEPTION 'Each county or town must be a name of up to 60 characters.' USING ERRCODE = '22023'; END IF;
    END LOOP;
    v_cv := jsonb_build_object('counties', coalesce(v_cv -> 'counties', '[]'::jsonb), 'towns', coalesce(v_cv -> 'towns', '[]'::jsonb));
  ELSE
    IF jsonb_typeof(v_cv -> 'threshold') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'Give a threshold between 0 and 1 (for example 0.85).' USING ERRCODE = '22023'; END IF;
    v_thr := (v_cv ->> 'threshold')::numeric;
    IF v_thr <= 0 OR v_thr > 1 THEN RAISE EXCEPTION 'Give a threshold between 0 and 1 (for example 0.85).' USING ERRCODE = '22023'; END IF;
    v_cv := jsonb_build_object('threshold', v_thr);
  END IF;
  IF p_effective_to IS NOT NULL AND p_effective_to <= v_from THEN RAISE EXCEPTION 'The end date must be after the start date.' USING ERRCODE = '22023'; END IF;
  IF p_is_active IS NULL THEN RAISE EXCEPTION 'Say whether the adjustment is active.' USING ERRCODE = '22023'; END IF;
  IF p_category IS NOT NULL AND NOT EXISTS (SELECT 1 FROM network_vehicle_categories WHERE id = p_category) THEN RAISE EXCEPTION 'Vehicle category not found.' USING ERRCODE = '22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('net_logistics', 0));
  IF p_id IS NULL THEN
    IF EXISTS (SELECT 1 FROM network_delivery_adjustments WHERE code = v_code) THEN RAISE EXCEPTION 'That code is already used.' USING ERRCODE = '22023'; END IF;
    INSERT INTO network_delivery_adjustments (code, name, adjust_type, amount, condition_type, condition_value, applies_to_category_id, effective_from, effective_to, is_active)
    VALUES (v_code, btrim(p_name), v_type, p_amount, v_cond, v_cv, p_category, v_from, p_effective_to, p_is_active) RETURNING id INTO v_id;
  ELSE
    SELECT to_jsonb(a) INTO v_before FROM network_delivery_adjustments a WHERE a.id = p_id FOR UPDATE;
    IF v_before IS NULL THEN RAISE EXCEPTION 'Adjustment not found.' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM network_delivery_adjustments WHERE code = v_code AND id <> p_id) THEN RAISE EXCEPTION 'That code is already used.' USING ERRCODE = '22023'; END IF;
    UPDATE network_delivery_adjustments SET code = v_code, name = btrim(p_name), adjust_type = v_type, amount = p_amount, condition_type = v_cond, condition_value = v_cv,
      applies_to_category_id = p_category, effective_from = v_from, effective_to = p_effective_to, is_active = p_is_active, updated_at = now() WHERE id = p_id;
  END IF;
  SELECT to_jsonb(a) INTO v_after FROM network_delivery_adjustments a WHERE a.id = v_id;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_ADJUSTMENT_SAVED', NULL, 'network_delivery_adjustments', v_id::text, v_before, v_after, btrim(p_reason));
  RETURN v_after;
END $$;

-- A policy takes effect on its date (today or later). Saving for a date that has not arrived yet replaces that scheduled row; a policy already in force is never changed.
CREATE OR REPLACE FUNCTION network_admin_save_policy(p_effective_from date, p_trip_mode text, p_return_factor numeric, p_max_vehicles integer, p_validity_minutes integer,
    p_default_pickup_allowed boolean, p_min_goods_value numeric, p_allow_estimate_fallback boolean, p_road_factor numeric, p_max_distance_km numeric, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_today date := _net_today(); v_before jsonb; v_after jsonb; v_id uuid; v_mode text := upper(coalesce(p_trip_mode, ''));
BEGIN
  v_admin := _net_admin(ARRAY['LOGISTICS']);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF p_effective_from IS NULL OR p_effective_from < v_today THEN RAISE EXCEPTION 'A policy cannot start in the past.' USING ERRCODE = '22023'; END IF;
  IF v_mode NOT IN ('ONE_WAY_BILLED','ROUND_TRIP') THEN RAISE EXCEPTION 'The trip mode must be ONE_WAY_BILLED or ROUND_TRIP.' USING ERRCODE = '22023'; END IF;
  IF p_return_factor IS NULL OR p_return_factor < 0 OR p_return_factor > 1 THEN RAISE EXCEPTION 'The return factor must be between 0 and 1.' USING ERRCODE = '22023'; END IF;
  IF p_max_vehicles IS NULL OR p_max_vehicles NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Vehicles per order must be between 1 and 20.' USING ERRCODE = '22023'; END IF;
  IF p_validity_minutes IS NULL OR p_validity_minutes NOT BETWEEN 5 AND 1440 THEN RAISE EXCEPTION 'A quote must stay valid for 5 to 1440 minutes.' USING ERRCODE = '22023'; END IF;
  IF p_default_pickup_allowed IS NULL OR p_allow_estimate_fallback IS NULL THEN RAISE EXCEPTION 'Say whether collection is allowed and whether estimated distance may be used.' USING ERRCODE = '22023'; END IF;
  IF p_min_goods_value IS NOT NULL AND (p_min_goods_value < 0 OR p_min_goods_value > 100000000) THEN RAISE EXCEPTION 'The minimum goods value must be zero or more.' USING ERRCODE = '22023'; END IF;
  IF p_road_factor IS NULL OR p_road_factor < 1 OR p_road_factor > 3 THEN RAISE EXCEPTION 'The road factor must be between 1 and 3.' USING ERRCODE = '22023'; END IF;
  IF p_max_distance_km IS NULL OR p_max_distance_km < 1 OR p_max_distance_km > 5000 THEN RAISE EXCEPTION 'The longest delivery distance must be between 1 and 5000 km.' USING ERRCODE = '22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('net_logistics', 0));
  SELECT p.id, to_jsonb(p) INTO v_id, v_before FROM network_delivery_policies p WHERE p.effective_from = p_effective_from FOR UPDATE;
  IF v_id IS NOT NULL AND p_effective_from <= v_today THEN RAISE EXCEPTION 'A policy that is already in force cannot be changed. Choose a later date.' USING ERRCODE = '22023'; END IF;
  IF v_id IS NULL THEN
    INSERT INTO network_delivery_policies (effective_from, trip_mode, return_factor, max_vehicles_per_order, quote_validity_minutes, default_pickup_allowed, min_goods_value_for_delivery,
      allow_estimate_fallback, road_factor, max_distance_km, created_by)
    VALUES (p_effective_from, v_mode, p_return_factor, p_max_vehicles, p_validity_minutes, p_default_pickup_allowed, p_min_goods_value, p_allow_estimate_fallback, p_road_factor, p_max_distance_km, v_admin)
    RETURNING id INTO v_id;
  ELSE
    UPDATE network_delivery_policies SET trip_mode = v_mode, return_factor = p_return_factor, max_vehicles_per_order = p_max_vehicles, quote_validity_minutes = p_validity_minutes,
      default_pickup_allowed = p_default_pickup_allowed, min_goods_value_for_delivery = p_min_goods_value, allow_estimate_fallback = p_allow_estimate_fallback,
      road_factor = p_road_factor, max_distance_km = p_max_distance_km, created_by = v_admin WHERE id = v_id;
  END IF;
  SELECT to_jsonb(p) INTO v_after FROM network_delivery_policies p WHERE p.id = v_id;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_POLICY_SAVED', NULL, 'network_delivery_policies', v_id::text, v_before, v_after, btrim(p_reason));
  RETURN v_after;
END $$;

-- an administrator enters a road distance from a supplier's dispatch place to a destination pin (kept 90 days)
CREATE OR REPLACE FUNCTION network_admin_set_distance(p_origin_location uuid, p_dest_lat numeric, p_dest_lng numeric, p_road_km numeric, p_duration_min numeric, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; o network_business_locations; v_key text; v_before jsonb; v_after jsonb;
BEGIN
  v_admin := _net_admin(ARRAY['LOGISTICS']);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF p_dest_lat IS NULL OR p_dest_lng IS NULL OR p_dest_lat NOT BETWEEN -90 AND 90 OR p_dest_lng NOT BETWEEN -180 AND 180 THEN RAISE EXCEPTION 'Give the destination as latitude and longitude.' USING ERRCODE = '22023'; END IF;
  IF p_road_km IS NULL OR p_road_km <= 0 OR p_road_km > 5000 THEN RAISE EXCEPTION 'The road distance must be more than zero and at most 5000 km.' USING ERRCODE = '22023'; END IF;
  IF p_duration_min IS NOT NULL AND p_duration_min < 0 THEN RAISE EXCEPTION 'The travel time cannot be negative.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO o FROM network_business_locations WHERE id = p_origin_location AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Origin place not found.' USING ERRCODE = '22023'; END IF;
  v_key := _net_geo_key(o.latitude, o.longitude, p_dest_lat, p_dest_lng);
  SELECT to_jsonb(c) INTO v_before FROM network_distance_cache c WHERE c.key = v_key;
  INSERT INTO network_distance_cache (key, road_km, duration_min, provider, source, fetched_at, expires_at)
  VALUES (v_key, round(p_road_km, 2), p_duration_min, 'ADMIN', 'ADMIN', now(), now() + interval '90 days')
  ON CONFLICT (key) DO UPDATE SET road_km = EXCLUDED.road_km, duration_min = EXCLUDED.duration_min, provider = EXCLUDED.provider, source = EXCLUDED.source, fetched_at = now(), expires_at = EXCLUDED.expires_at;
  SELECT to_jsonb(c) INTO v_after FROM network_distance_cache c WHERE c.key = v_key;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_DISTANCE_SET', o.tenant_id, 'network_distance_cache', v_key, v_before, v_after, btrim(p_reason));
  RETURN v_after;
END $$;

-- the shared product's weight and volume of ONE selling unit (a seller's own offer value, if any, wins)
CREATE OR REPLACE FUNCTION network_admin_set_product_load(p_product uuid, p_weight_kg numeric, p_volume_m3 numeric, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_admin uuid; v_before jsonb; v_after jsonb;
BEGIN
  v_admin := _net_admin(ARRAY['CATALOGUE','LOGISTICS']);
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  IF (p_weight_kg IS NOT NULL AND (p_weight_kg <= 0 OR p_weight_kg > 100000)) OR (p_volume_m3 IS NOT NULL AND (p_volume_m3 <= 0 OR p_volume_m3 > 1000)) THEN
    RAISE EXCEPTION 'Weight and volume must be more than zero (up to 100,000 kg and 1,000 cubic metres).' USING ERRCODE = '22023';
  END IF;
  SELECT jsonb_build_object('unit_weight_kg', unit_weight_kg, 'unit_volume_m3', unit_volume_m3) INTO v_before FROM network_products WHERE id = p_product FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Product not found.' USING ERRCODE = '22023'; END IF;
  UPDATE network_products SET unit_weight_kg = round(p_weight_kg, 4), unit_volume_m3 = round(p_volume_m3, 6) WHERE id = p_product;
  SELECT jsonb_build_object('unit_weight_kg', unit_weight_kg, 'unit_volume_m3', unit_volume_m3) INTO v_after FROM network_products WHERE id = p_product;
  PERFORM _net_admin_audit(v_admin, 'ADMIN_PRODUCT_LOAD_SET', NULL, 'network_products', p_product::text, v_before, v_after, btrim(p_reason));
  RETURN v_after;
END $$;

-- ============================================================ service role only: for the road-distance Edge Function (not built) ============================================================

-- where an offer's goods leave from (the Edge Function needs it; a buyer must never get it)
CREATE OR REPLACE FUNCTION network_distance_origin(p_offer_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object('lat', l.latitude, 'lng', l.longitude) FROM network_offers o, LATERAL _net_dispatch_location(o.tenant_id) l WHERE o.id = p_offer_id AND l.id IS NOT NULL
$$;

CREATE OR REPLACE FUNCTION network_record_distance(p_origin_lat numeric, p_origin_lng numeric, p_dest_lat numeric, p_dest_lng numeric, p_road_km numeric, p_duration_min numeric, p_provider text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_origin_lat IS NULL OR p_origin_lng IS NULL OR p_dest_lat IS NULL OR p_dest_lng IS NULL OR p_road_km IS NULL OR p_road_km <= 0 OR p_road_km > 5000
     OR length(btrim(coalesce(p_provider, ''))) NOT BETWEEN 2 AND 40 THEN RAISE EXCEPTION 'A distance needs both ends, a distance above zero, and the provider name.' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_distance_cache (key, road_km, duration_min, provider, source, fetched_at, expires_at)
  VALUES (_net_geo_key(p_origin_lat, p_origin_lng, p_dest_lat, p_dest_lng), round(p_road_km, 2), p_duration_min, btrim(p_provider), 'PROVIDER', now(), now() + interval '90 days')
  ON CONFLICT (key) DO UPDATE SET road_km = EXCLUDED.road_km, duration_min = EXCLUDED.duration_min, provider = EXCLUDED.provider, source = EXCLUDED.source, fetched_at = now(), expires_at = EXCLUDED.expires_at;
END $$;

-- ============================================================ who may call what ============================================================
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY[
    '_net_rate_overlap_guard()', '_net_geo_key(numeric,numeric,numeric,numeric)', '_net_haversine_km(numeric,numeric,numeric,numeric)', '_net_policy_on(date)',
    '_net_dispatch_location(uuid)', '_net_distance(numeric,numeric,numeric,numeric,boolean,numeric)', '_net_quote_public(network_delivery_quotes)',
    'network_distance_origin(uuid)', 'network_record_distance(numeric,numeric,numeric,numeric,numeric,numeric,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY[
    'network_my_delivery_settings()', 'network_set_delivery_settings(boolean,numeric)', 'network_offer_load(uuid)', 'network_set_offer_load(uuid,numeric,numeric)',
    'network_quote_delivery(jsonb,text,uuid,numeric,numeric,text,text)', 'network_get_delivery_quote(uuid)',
    'network_admin_logistics()', 'network_admin_save_vehicle_category(uuid,text,text,text,numeric,numeric,integer,boolean,integer,text)',
    'network_admin_save_rate(uuid,numeric,numeric,numeric,date,text)',
    'network_admin_save_adjustment(uuid,text,text,text,numeric,text,jsonb,uuid,date,date,boolean,text)',
    'network_admin_save_policy(date,text,numeric,integer,integer,boolean,numeric,boolean,numeric,numeric,text)',
    'network_admin_set_distance(uuid,numeric,numeric,numeric,numeric,text)', 'network_admin_set_product_load(uuid,numeric,numeric,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN   -- Supabase's service role: only the Edge Function may call these two
    GRANT EXECUTE ON FUNCTION network_distance_origin(uuid) TO service_role;
    GRANT EXECUTE ON FUNCTION network_record_distance(numeric,numeric,numeric,numeric,numeric,numeric,text) TO service_role;
  END IF;
END $$;
