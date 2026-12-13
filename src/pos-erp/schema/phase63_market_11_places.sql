-- 0011_market_places.sql   (Umova Market: other places of a shop on the market, and a shopper's saved places)
-- Run after 0010. Safe to run twice.
-- One source of truth: the places are typed ONCE in My Business Profile > My places (network_business_locations). Here the owner only chooses, per place,
-- whether it is shown on Umova Market, what kind it is (branch, warehouse, collection point), and a short note. Nothing about a place is typed twice.
-- Shoppers see a published place's label, kind, town, county, note and (only if the owner shares it) a pin rounded to about 110 m. Never the address words, stock or tenant id.

CREATE TABLE IF NOT EXISTS market_shop_places (
  location_id uuid PRIMARY KEY REFERENCES network_business_locations(id) ON DELETE CASCADE,
  tenant_id uuid NOT NULL,
  kind text NOT NULL DEFAULT 'BRANCH' CHECK (kind IN ('BRANCH','WAREHOUSE','COLLECTION_POINT')),
  is_public boolean NOT NULL DEFAULT false,
  share_pin boolean NOT NULL DEFAULT false,
  note text CHECK (note IS NULL OR length(note) <= 200),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (NOT share_pin OR is_public)
);
CREATE INDEX IF NOT EXISTS market_shop_places_tenant_idx ON market_shop_places (tenant_id) WHERE is_public;
ALTER TABLE market_shop_places ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_shop_places FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS market_saved_places (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  label text NOT NULL CHECK (length(btrim(label)) BETWEEN 1 AND 40),
  town text CHECK (town IS NULL OR length(town) <= 60),
  lat numeric(9,6) NOT NULL CHECK (lat BETWEEN -90 AND 90),
  lng numeric(9,6) NOT NULL CHECK (lng BETWEEN -180 AND 180),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS market_saved_places_label_uq ON market_saved_places (user_id, lower(btrim(label)));
ALTER TABLE market_saved_places ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_saved_places FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------- shop side
CREATE OR REPLACE FUNCTION market_my_places() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('settings.manage', 'products.manage', 'sales.view', 'sales.create');
  v_me := _mkt_seller();
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(jsonb_build_object('location_id', l.id, 'label', l.label, 'town', l.town, 'county', l.county,
      'is_main', l.is_default, 'has_pin', true, 'kind', coalesce(p.kind, 'BRANCH'), 'is_public', coalesce(p.is_public, false), 'share_pin', coalesce(p.share_pin, false), 'note', p.note)
      ORDER BY l.is_default DESC, l.label)
    FROM network_business_locations l LEFT JOIN market_shop_places p ON p.location_id = l.id WHERE l.tenant_id = v_me AND l.is_active), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION market_set_place(p_location_id uuid, p_kind text, p_public boolean, p_share_pin boolean DEFAULT false, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; l network_business_locations; v_note text := nullif(btrim(coalesce(p_note, '')), '');
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _mkt_seller();
  SELECT * INTO l FROM network_business_locations WHERE id = p_location_id AND tenant_id = v_me AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
  IF l.is_default THEN RAISE EXCEPTION 'This is your main place. It is the shop itself: change it in My Business Profile.' USING ERRCODE = 'P0413'; END IF;
  IF coalesce(p_kind, '') NOT IN ('BRANCH','WAREHOUSE','COLLECTION_POINT') THEN RAISE EXCEPTION 'Choose branch, warehouse or collection point.' USING ERRCODE = '22023'; END IF;
  IF p_public IS NULL OR coalesce(p_share_pin, false) AND NOT p_public THEN RAISE EXCEPTION 'A place must be shown on the market before its pin can be shared.' USING ERRCODE = '22023'; END IF;
  IF v_note IS NOT NULL AND length(v_note) > 200 THEN RAISE EXCEPTION 'The note is too long (200 characters at most).' USING ERRCODE = '22023'; END IF;
  IF p_public THEN
    IF NOT EXISTS (SELECT 1 FROM market_seller_profiles WHERE tenant_id = v_me) THEN RAISE EXCEPTION 'Set up your market shop first.' USING ERRCODE = 'P0413'; END IF;
    IF l.town IS NULL OR btrim(l.town) = '' THEN RAISE EXCEPTION 'Add the town to this place in My Business Profile before showing it.' USING ERRCODE = 'P0413'; END IF;
    IF (SELECT count(*) FROM market_shop_places mp JOIN network_business_locations nl ON nl.id = mp.location_id WHERE mp.tenant_id = v_me AND mp.is_public AND nl.is_active AND mp.location_id <> l.id) >= 10 THEN RAISE EXCEPTION 'You can show at most 10 other places.' USING ERRCODE = 'P0413'; END IF;
  END IF;
  INSERT INTO market_shop_places (location_id, tenant_id, kind, is_public, share_pin, note) VALUES (l.id, v_me, p_kind, p_public, coalesce(p_share_pin, false) AND p_public, v_note)
  ON CONFLICT (location_id) DO UPDATE SET kind = EXCLUDED.kind, is_public = EXCLUDED.is_public, share_pin = EXCLUDED.share_pin, note = EXCLUDED.note, updated_at = now();
  RETURN jsonb_build_object('ok', true);
END $$;

-- ---------------------------------------------------------------- shopper side (open to visitors): the other places of one shop
CREATE OR REPLACE FUNCTION market_shop_places(p_seller_id uuid, p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s market_seller_profiles;
BEGIN
  SELECT * INTO s FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE';
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', true, 'items', '[]'::jsonb); END IF;
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(x ORDER BY x ->> 'label') FROM (
    SELECT jsonb_build_object('label', l.label, 'kind', p.kind, 'town', l.town, 'county', l.county, 'note', p.note,
        'pin', CASE WHEN p.share_pin THEN jsonb_build_object('lat', round(l.latitude, 3), 'lng', round(l.longitude, 3)) END,
        'distance_km', CASE WHEN p.share_pin AND _mkt_point_ok(p_lat, p_lng) THEN round(_mkt_km_fine(p_lat, p_lng, l.latitude, l.longitude) * 2) / 2 END) AS x
      FROM market_shop_places p JOIN network_business_locations l ON l.id = p.location_id
     WHERE p.tenant_id = s.tenant_id AND p.is_public AND l.is_active AND l.tenant_id = s.tenant_id AND NOT l.is_default) q), '[]'::jsonb));
END $$;

-- ---------------------------------------------------------------- shopper's saved places (private)
CREATE OR REPLACE FUNCTION market_my_saved_places() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v uuid := _mkt_buyer();
BEGIN
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'label', label, 'town', town, 'lat', lat, 'lng', lng) ORDER BY label)
    FROM market_saved_places WHERE user_id = v), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION market_save_place(p_label text, p_lat numeric, p_lng numeric, p_town text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v uuid := _mkt_buyer(); v_label text := btrim(coalesce(p_label, '')); v_town text := nullif(btrim(coalesce(p_town, '')), '');
BEGIN
  IF length(v_label) NOT BETWEEN 1 AND 40 THEN RAISE EXCEPTION 'Give the place a short name (up to 40 letters).' USING ERRCODE = '22023'; END IF;
  IF v_town IS NOT NULL AND length(v_town) > 60 THEN RAISE EXCEPTION 'The town name is too long.' USING ERRCODE = '22023'; END IF;
  IF NOT _mkt_point_ok(p_lat, p_lng) THEN RAISE EXCEPTION 'That is not a valid place on the map.' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM market_saved_places WHERE user_id = v AND lower(btrim(label)) = lower(v_label)) AND (SELECT count(*) FROM market_saved_places WHERE user_id = v) >= 10 THEN
    RAISE EXCEPTION 'You can save up to 10 places. Remove one first.' USING ERRCODE = 'P0413'; END IF;
  INSERT INTO market_saved_places (user_id, label, town, lat, lng) VALUES (v, v_label, v_town, round(p_lat, 5), round(p_lng, 5))
  ON CONFLICT (user_id, lower(btrim(label))) DO UPDATE SET town = EXCLUDED.town, lat = EXCLUDED.lat, lng = EXCLUDED.lng;
  RETURN jsonb_build_object('ok', true);
END $$;

CREATE OR REPLACE FUNCTION market_delete_saved_place(p_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v uuid := _mkt_buyer(); n integer;
BEGIN
  DELETE FROM market_saved_places WHERE id = p_id AND user_id = v; GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

DO $$ DECLARE f text; BEGIN
  REVOKE ALL ON FUNCTION market_shop_places(uuid,numeric,numeric) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION market_shop_places(uuid,numeric,numeric) TO anon, authenticated;
  FOREACH f IN ARRAY ARRAY['market_my_places()','market_set_place(uuid,text,boolean,boolean,text)','market_my_saved_places()','market_save_place(text,numeric,numeric,text)','market_delete_saved_place(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
