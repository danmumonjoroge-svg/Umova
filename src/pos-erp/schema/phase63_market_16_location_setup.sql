-- 0016_location_setup.sql   (My Business: easy, phone-first business location setup; NO new location table)
-- Run after 0015 and after the network phases (36, 57). If the network tables are missing it says so and does nothing. Safe to run twice.
--
-- WHAT THIS ADDS TO THE EXISTING network_business_locations ("My places"; the one source of truth the Umova Market already follows)
--   area_text          estate, market, street or shopping centre (up to 80 characters)
--   landmark           a nearby landmark, optional (up to 100)
--   gps_accuracy_m     how sure the phone's GPS was when the pin was taken, in metres; kept internally, never shown as coordinates
--   pin_confirmed_at   when the OWNER looked at the map and confirmed the pin is on the right spot (set by the new setup screen)
-- "Address in words" (address_text) stays and becomes "Extra directions (private)". Nothing here changes who can see what: other businesses see town and county only,
-- shoppers see a pin only if the owner chose to share it on Umova Market, and then only rounded (see 0010/0011).
--
-- network_save_location gets four optional arguments at the END; old calls keep working (they simply leave the pin "not confirmed").
-- network_location_status() answers the dashboard question: NOT_SET, NEEDS_CONFIRMATION or SAVED, for the main place.
-- The main-place and dispatch-point rules are exactly the ones already in network_save_location (one main place, the main place cannot be switched off directly,
-- the first place is main and a dispatch point, at most 20 places, advisory lock against two phones saving at once).
-- the full network places table (phase 57) has is_dispatch_point; a reduced test copy does not, and is skipped
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'network_business_locations' AND column_name = 'is_dispatch_point') THEN
    RAISE NOTICE '0016 skipped: the full network places table is not in this database (apply phases 36 and 57 first).';
  END IF;
END $$;

DO $mig$ BEGIN
IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'network_business_locations' AND column_name = 'is_dispatch_point') THEN RETURN; END IF;

ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS area_text text;
ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS landmark text;
ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS gps_accuracy_m integer;
ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS pin_confirmed_at timestamptz;
IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'network_business_locations_area_len') THEN
  ALTER TABLE network_business_locations ADD CONSTRAINT network_business_locations_area_len CHECK (area_text IS NULL OR length(area_text) <= 80);
  ALTER TABLE network_business_locations ADD CONSTRAINT network_business_locations_landmark_len CHECK (landmark IS NULL OR length(landmark) <= 100);
  ALTER TABLE network_business_locations ADD CONSTRAINT network_business_locations_accuracy_range CHECK (gps_accuracy_m IS NULL OR gps_accuracy_m BETWEEN 0 AND 100000);
END IF;

EXECUTE $f$
CREATE OR REPLACE FUNCTION _net_location_json(l network_business_locations) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $b$
  SELECT jsonb_build_object('id', l.id, 'label', l.label, 'latitude', l.latitude, 'longitude', l.longitude, 'address_text', l.address_text,
    'county', l.county, 'town', l.town, 'is_default', l.is_default, 'is_dispatch_point', l.is_dispatch_point,
    'geocode_source', l.geocode_source, 'verified_at', l.verified_at,
    'area_text', l.area_text, 'landmark', l.landmark, 'gps_accuracy_m', l.gps_accuracy_m, 'pin_confirmed_at', l.pin_confirmed_at)
$b$
$f$;

DROP FUNCTION IF EXISTS network_save_location(uuid, text, numeric, numeric, text, text, text, boolean, boolean, text);

EXECUTE $f$
CREATE OR REPLACE FUNCTION network_save_location(
  p_id uuid, p_label text, p_latitude numeric, p_longitude numeric, p_address_text text DEFAULT NULL, p_county text DEFAULT NULL,
  p_town text DEFAULT NULL, p_is_default boolean DEFAULT NULL, p_is_dispatch_point boolean DEFAULT NULL, p_geocode_source text DEFAULT 'PIN',
  p_area_text text DEFAULT NULL, p_landmark text DEFAULT NULL, p_gps_accuracy_m integer DEFAULT NULL, p_pin_confirmed boolean DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $b$
DECLARE v_me uuid; v_label text; v_lat numeric(9,6); v_lng numeric(9,6); v_old network_business_locations; v_id uuid; v_first boolean; v_src text := coalesce(p_geocode_source, 'PIN');
        v_conf timestamptz;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  v_label := btrim(coalesce(p_label, ''));
  IF length(v_label) NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'Give the place a name (up to 60 characters).' USING ERRCODE = '22023'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL OR p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180
     OR (abs(p_latitude) < 0.0001 AND abs(p_longitude) < 0.0001) THEN
    RAISE EXCEPTION 'Put the place on the map: a pin is needed.' USING ERRCODE = '22023';
  END IF;
  IF v_src NOT IN ('PIN','ADDRESS','MANUAL') THEN RAISE EXCEPTION 'Unknown pin source.' USING ERRCODE = '22023'; END IF;
  IF p_address_text IS NOT NULL AND length(p_address_text) > 300 THEN RAISE EXCEPTION 'The directions are too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_county, '')) > 60 OR length(coalesce(p_town, '')) > 60 THEN RAISE EXCEPTION 'County and town can be 60 characters at most.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_area_text, '')) > 80 THEN RAISE EXCEPTION 'The estate, market or street can be 80 characters at most.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_landmark, '')) > 100 THEN RAISE EXCEPTION 'The landmark can be 100 characters at most.' USING ERRCODE = '22023'; END IF;
  IF p_gps_accuracy_m IS NOT NULL AND p_gps_accuracy_m NOT BETWEEN 0 AND 100000 THEN RAISE EXCEPTION 'The location accuracy is not valid.' USING ERRCODE = '22023'; END IF;
  v_lat := round(p_latitude, 6); v_lng := round(p_longitude, 6);
  PERFORM pg_advisory_xact_lock(hashtextextended('net_loc:' || v_me::text, 0));   -- two phones saving at once cannot make two defaults
  v_first := NOT EXISTS (SELECT 1 FROM network_business_locations WHERE tenant_id = v_me AND is_active AND id IS DISTINCT FROM p_id);
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM network_business_locations WHERE tenant_id = v_me AND is_active) >= 20 THEN
      RAISE EXCEPTION 'A business can have at most 20 places.' USING ERRCODE = '22023';
    END IF;
    IF coalesce(p_is_default, false) THEN UPDATE network_business_locations SET is_default = false, updated_at = now() WHERE tenant_id = v_me AND is_active AND is_default; END IF;
    INSERT INTO network_business_locations (tenant_id, label, latitude, longitude, address_text, county, town, is_default, is_dispatch_point, geocode_source, area_text, landmark, gps_accuracy_m, pin_confirmed_at)
    VALUES (v_me, v_label, v_lat, v_lng, nullif(btrim(p_address_text), ''), nullif(btrim(p_county), ''), nullif(btrim(p_town), ''),
            v_first OR coalesce(p_is_default, false), v_first OR coalesce(p_is_dispatch_point, false), v_src,
            nullif(btrim(p_area_text), ''), nullif(btrim(p_landmark), ''), p_gps_accuracy_m, CASE WHEN p_pin_confirmed IS TRUE THEN now() END)
    RETURNING id INTO v_id;
  ELSE
    SELECT * INTO v_old FROM network_business_locations WHERE id = p_id AND tenant_id = v_me AND is_active FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
    IF p_is_default = false AND v_old.is_default THEN RAISE EXCEPTION 'Choose another place as the default instead.' USING ERRCODE = '22023'; END IF;
    IF p_is_default = true AND NOT v_old.is_default THEN UPDATE network_business_locations SET is_default = false, updated_at = now() WHERE tenant_id = v_me AND is_active AND is_default; END IF;
    -- the owner's confirmation: given now, or kept while the pin has not moved, and lost when the pin moves without a new confirmation
    v_conf := CASE WHEN p_pin_confirmed IS TRUE THEN now()
                   WHEN (v_old.latitude, v_old.longitude) IS NOT DISTINCT FROM (v_lat, v_lng) THEN v_old.pin_confirmed_at END;
    UPDATE network_business_locations SET label = v_label, latitude = v_lat, longitude = v_lng,
      address_text = nullif(btrim(p_address_text), ''), county = nullif(btrim(p_county), ''), town = nullif(btrim(p_town), ''),
      is_default = coalesce(p_is_default, is_default), is_dispatch_point = coalesce(p_is_dispatch_point, is_dispatch_point), geocode_source = v_src,
      area_text = nullif(btrim(p_area_text), ''), landmark = nullif(btrim(p_landmark), ''), gps_accuracy_m = p_gps_accuracy_m, pin_confirmed_at = v_conf,
      verified_at = CASE WHEN (v_old.latitude, v_old.longitude) IS DISTINCT FROM (v_lat, v_lng) THEN NULL ELSE verified_at END, updated_at = now()
    WHERE id = p_id;
    v_id := p_id;
  END IF;
  PERFORM _net_audit(v_me, 'NETWORK_LOCATION_SAVED', 'network_business_locations', v_id, NULL);
  RETURN _net_locations_json(v_me);
END $b$
$f$;

EXECUTE $f$
CREATE OR REPLACE FUNCTION network_location_status() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$
DECLARE v_me uuid; l network_business_locations;
BEGIN
  PERFORM pos_require('settings.manage', 'purchases.create', 'inventory.view', 'products.manage', 'sales.view', 'sales.create');
  v_me := _net_me();
  SELECT * INTO l FROM network_business_locations WHERE tenant_id = v_me AND is_active ORDER BY is_default DESC, created_at, id LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'NOT_SET'); END IF;
  RETURN jsonb_build_object('status', CASE WHEN l.pin_confirmed_at IS NULL THEN 'NEEDS_CONFIRMATION' ELSE 'SAVED' END, 'place_id', l.id, 'label', l.label, 'town', l.town, 'county', l.county);
END $b$
$f$;

REVOKE ALL ON FUNCTION network_save_location(uuid, text, numeric, numeric, text, text, text, boolean, boolean, text, text, text, integer, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION network_save_location(uuid, text, numeric, numeric, text, text, text, boolean, boolean, text, text, text, integer, boolean) TO authenticated;
REVOKE ALL ON FUNCTION network_location_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION network_location_status() TO authenticated;
END $mig$;
