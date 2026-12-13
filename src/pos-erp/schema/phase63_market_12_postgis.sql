-- 0012_market_postgis.sql   (Umova Market: PostGIS for "shops near me", when the extension is available)
-- Run after 0011. Safe to run twice. SAFE TO RUN WITHOUT POSTGIS: if the extension cannot be enabled, this file only prints a notice and the
-- search keeps using the latitude/longitude box from 0002 (same results, slower at very large size).
--   * enables the postgis extension (Supabase: it lives in the "extensions" schema; the dashboard's Database > Extensions page does the same)
--   * adds a stored point (`geog`, kept in step by a trigger) to market_seller_profiles with a GiST index
--   * replaces _mkt_near_tenants so searches by distance use ST_DWithin on that index
-- Nothing a shopper sees changes: the exact distance test, the 0.5 km rounding and the privacy rules are untouched.
DO $$
DECLARE v_schema text;
BEGIN
  BEGIN
    CREATE SCHEMA IF NOT EXISTS extensions;
    IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'postgis') THEN CREATE EXTENSION postgis WITH SCHEMA extensions; END IF;
  EXCEPTION WHEN others THEN
    RAISE NOTICE 'PostGIS is not available here (%). Skipping: searches keep using the latitude/longitude box.', SQLERRM;
    RETURN;
  END;
  SELECT n.nspname INTO v_schema FROM pg_extension e JOIN pg_namespace n ON n.oid = e.extnamespace WHERE e.extname = 'postgis';
  IF v_schema IS NULL THEN RETURN; END IF;
  EXECUTE format('ALTER TABLE market_seller_profiles ADD COLUMN IF NOT EXISTS geog %I.geography(Point,4326)', v_schema);
  EXECUTE format($f$CREATE OR REPLACE FUNCTION _mkt_set_geog() RETURNS trigger LANGUAGE plpgsql SET search_path = public, %I, pg_temp AS $b$
    BEGIN
      IF NEW.latitude IS NULL OR NEW.longitude IS NULL THEN NEW.geog := NULL;
      ELSE NEW.geog := ST_SetSRID(ST_MakePoint(NEW.longitude::float8, NEW.latitude::float8), 4326)::geography; END IF;
      RETURN NEW;
    END $b$ $f$, v_schema);
  DROP TRIGGER IF EXISTS market_set_geog ON market_seller_profiles;
  CREATE TRIGGER market_set_geog BEFORE INSERT OR UPDATE OF latitude, longitude ON market_seller_profiles FOR EACH ROW EXECUTE FUNCTION _mkt_set_geog();
  UPDATE market_seller_profiles SET latitude = latitude WHERE latitude IS NOT NULL AND geog IS NULL;   -- fills the stored point for existing shops
  CREATE INDEX IF NOT EXISTS market_seller_geog_idx ON market_seller_profiles USING gist (geog) WHERE is_public AND geog IS NOT NULL;
  EXECUTE format($f$CREATE OR REPLACE FUNCTION _mkt_near_gis(p_lat numeric, p_lng numeric, p_km numeric) RETURNS SETOF uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, %I, pg_temp AS $b$
    SELECT s.tenant_id FROM market_seller_profiles s
     WHERE s.is_public AND s.geog IS NOT NULL AND ST_DWithin(s.geog, ST_SetSRID(ST_MakePoint(p_lng::float8, p_lat::float8), 4326)::geography, (p_km + 0.6) * 1000)
    $b$ $f$, v_schema);
  REVOKE ALL ON FUNCTION _mkt_near_gis(numeric,numeric,numeric) FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON FUNCTION _mkt_set_geog() FROM PUBLIC, anon, authenticated;
  -- the search now uses PostGIS
  CREATE OR REPLACE FUNCTION _mkt_near_tenants(p_lat numeric, p_lng numeric, p_km numeric) RETURNS SETOF uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$
    SELECT _mkt_near_gis(p_lat, p_lng, p_km)
  $b$;
  RAISE NOTICE 'PostGIS enabled in schema %; searches by distance now use it.', v_schema;
END $$;
