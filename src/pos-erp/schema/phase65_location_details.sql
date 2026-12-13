-- phase65_location_details.sql
-- Easy business-location setup (My Business Profile > "Set business location").
-- NOT applied to any real database. Run on staging first, after phase57 (and after phase63_market_09, which adds the market sync trigger). Safe to run twice.
--
-- What this adds, and nothing else:
--   * three OPTIONAL columns on the existing network_business_locations table (no new table, no second location store):
--       area_text       estate, market, street or shopping centre ("Gikomba Market, Row C")
--       landmark        a nearby landmark ("next to Total petrol station")
--       gps_accuracy_m  how sure the phone was, in metres, ONLY when the owner kept the phone's own pin; NULL once the owner moved the pin by hand
--   * network_save_location gets three extra trailing parameters (all optional), so every existing caller keeps working unchanged.
--   * the owner's own view (_net_location_json / network_my_locations) returns the new fields.
-- Privacy: nothing here is added to any shopper-facing or other-business-facing function. area_text, landmark and address_text stay private to the owner,
-- exactly like address_text today. The market keeps reading only town, county and the rounded pin the owner chose to share (0003 / 0009 / 0011).
-- Rules kept as before: one main place, the first place is main and a dispatch point, moving the pin clears "verified".

ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS area_text text;
ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS landmark text;
ALTER TABLE network_business_locations ADD COLUMN IF NOT EXISTS gps_accuracy_m numeric(8,1);

DO $$ BEGIN
  ALTER TABLE network_business_locations ADD CONSTRAINT network_business_locations_area_len CHECK (area_text IS NULL OR length(area_text) <= 100);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE network_business_locations ADD CONSTRAINT network_business_locations_landmark_len CHECK (landmark IS NULL OR length(landmark) <= 100);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN
  ALTER TABLE network_business_locations ADD CONSTRAINT network_business_locations_accuracy_range CHECK (gps_accuracy_m IS NULL OR gps_accuracy_m BETWEEN 0 AND 100000);
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE OR REPLACE FUNCTION _net_location_json(l network_business_locations) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_build_object('id', l.id, 'label', l.label, 'latitude', l.latitude, 'longitude', l.longitude, 'address_text', l.address_text,
    'county', l.county, 'town', l.town, 'is_default', l.is_default, 'is_dispatch_point', l.is_dispatch_point,
    'geocode_source', l.geocode_source, 'verified_at', l.verified_at,
    'area_text', l.area_text, 'landmark', l.landmark, 'gps_accuracy_m', l.gps_accuracy_m)
$$;

-- The old 10-argument version is replaced (not overloaded) so the API never sees two functions with the same name.
DROP FUNCTION IF EXISTS network_save_location(uuid, text, numeric, numeric, text, text, text, boolean, boolean, text);

-- p_id NULL adds a place; otherwise edits one of MY places. A real pin is required (the app never invents one).
-- On an edit, NULL for p_area_text / p_landmark means "keep what is stored"; an empty text clears it.
-- p_gps_accuracy_m: the phone's own accuracy when the pin is the phone's; when the pin moves and no accuracy is sent it is cleared; when the pin stays it is kept.
CREATE OR REPLACE FUNCTION network_save_location(
  p_id uuid, p_label text, p_latitude numeric, p_longitude numeric, p_address_text text DEFAULT NULL, p_county text DEFAULT NULL,
  p_town text DEFAULT NULL, p_is_default boolean DEFAULT NULL, p_is_dispatch_point boolean DEFAULT NULL, p_geocode_source text DEFAULT 'PIN',
  p_area_text text DEFAULT NULL, p_landmark text DEFAULT NULL, p_gps_accuracy_m numeric DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_label text; v_lat numeric(9,6); v_lng numeric(9,6); v_old network_business_locations; v_id uuid; v_first boolean; v_src text := coalesce(p_geocode_source, 'PIN');
        v_area text := nullif(btrim(coalesce(p_area_text, '')), ''); v_mark text := nullif(btrim(coalesce(p_landmark, '')), '');
        v_acc numeric(8,1) := CASE WHEN p_gps_accuracy_m BETWEEN 0 AND 100000 THEN round(p_gps_accuracy_m, 1) END; v_moved boolean;
BEGIN
  PERFORM pos_require('settings.manage');
  v_me := _net_me();
  v_label := btrim(coalesce(p_label, ''));
  IF length(v_label) NOT BETWEEN 1 AND 60 THEN RAISE EXCEPTION 'Give the place a name (up to 60 characters).' USING ERRCODE = '22023'; END IF;
  IF p_latitude IS NULL OR p_longitude IS NULL OR p_latitude NOT BETWEEN -90 AND 90 OR p_longitude NOT BETWEEN -180 AND 180 THEN
    RAISE EXCEPTION 'Put the place on the map: a pin is needed.' USING ERRCODE = '22023';
  END IF;
  IF v_src NOT IN ('PIN','ADDRESS','MANUAL') THEN RAISE EXCEPTION 'Unknown pin source.' USING ERRCODE = '22023'; END IF;
  IF p_address_text IS NOT NULL AND length(p_address_text) > 300 THEN RAISE EXCEPTION 'The directions are too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_county, '')) > 60 OR length(coalesce(p_town, '')) > 60 THEN RAISE EXCEPTION 'County and town can be 60 characters at most.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(v_area, '')) > 100 OR length(coalesce(v_mark, '')) > 100 THEN RAISE EXCEPTION 'The estate or market and the landmark can be 100 characters at most.' USING ERRCODE = '22023'; END IF;
  v_lat := round(p_latitude, 6); v_lng := round(p_longitude, 6);
  PERFORM pg_advisory_xact_lock(hashtextextended('net_loc:' || v_me::text, 0));   -- two phones saving at once cannot make two defaults
  v_first := NOT EXISTS (SELECT 1 FROM network_business_locations WHERE tenant_id = v_me AND is_active AND id IS DISTINCT FROM p_id);
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM network_business_locations WHERE tenant_id = v_me AND is_active) >= 20 THEN
      RAISE EXCEPTION 'A business can have at most 20 places.' USING ERRCODE = '22023';
    END IF;
    IF coalesce(p_is_default, false) THEN UPDATE network_business_locations SET is_default = false, updated_at = now() WHERE tenant_id = v_me AND is_active AND is_default; END IF;
    INSERT INTO network_business_locations (tenant_id, label, latitude, longitude, address_text, county, town, is_default, is_dispatch_point, geocode_source, area_text, landmark, gps_accuracy_m)
    VALUES (v_me, v_label, v_lat, v_lng, nullif(btrim(p_address_text), ''), nullif(btrim(p_county), ''), nullif(btrim(p_town), ''),
            v_first OR coalesce(p_is_default, false), v_first OR coalesce(p_is_dispatch_point, false), v_src, v_area, v_mark, v_acc)
    RETURNING id INTO v_id;
  ELSE
    SELECT * INTO v_old FROM network_business_locations WHERE id = p_id AND tenant_id = v_me AND is_active FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Place not found.' USING ERRCODE = '42501'; END IF;
    IF p_is_default = false AND v_old.is_default THEN RAISE EXCEPTION 'Choose another place as the default instead.' USING ERRCODE = '22023'; END IF;
    IF p_is_default = true AND NOT v_old.is_default THEN UPDATE network_business_locations SET is_default = false, updated_at = now() WHERE tenant_id = v_me AND is_active AND is_default; END IF;
    v_moved := (v_old.latitude, v_old.longitude) IS DISTINCT FROM (v_lat, v_lng);
    UPDATE network_business_locations SET label = v_label, latitude = v_lat, longitude = v_lng,
      address_text = nullif(btrim(p_address_text), ''), county = nullif(btrim(p_county), ''), town = nullif(btrim(p_town), ''),
      is_default = coalesce(p_is_default, is_default), is_dispatch_point = coalesce(p_is_dispatch_point, is_dispatch_point), geocode_source = v_src,
      area_text = CASE WHEN p_area_text IS NULL THEN area_text ELSE v_area END,
      landmark = CASE WHEN p_landmark IS NULL THEN landmark ELSE v_mark END,
      gps_accuracy_m = CASE WHEN v_acc IS NOT NULL THEN v_acc WHEN v_moved THEN NULL ELSE gps_accuracy_m END,
      verified_at = CASE WHEN v_moved THEN NULL ELSE verified_at END, updated_at = now()
    WHERE id = p_id;
    v_id := p_id;
  END IF;
  PERFORM _net_audit(v_me, 'NETWORK_LOCATION_SAVED', 'network_business_locations', v_id, NULL);
  RETURN _net_locations_json(v_me);
END $$;

DO $$ BEGIN
  REVOKE ALL ON FUNCTION network_save_location(uuid,text,numeric,numeric,text,text,text,boolean,boolean,text,text,text,numeric) FROM PUBLIC, anon;
  GRANT EXECUTE ON FUNCTION network_save_location(uuid,text,numeric,numeric,text,text,text,boolean,boolean,text,text,text,numeric) TO authenticated;
END $$;

-- Rollback (only if nothing depends on it): re-run the network_save_location block of phase57, then
--   ALTER TABLE network_business_locations DROP COLUMN area_text, DROP COLUMN landmark, DROP COLUMN gps_accuracy_m;
