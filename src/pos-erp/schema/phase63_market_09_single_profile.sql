-- Umova Market 0009: ONE business profile. Run after 0003 (which now defines the single-profile functions).
-- 1. removes the old market_save_profile that took the name, address, hours, phone and pin a second time;
-- 2. keeps the market copy in step with My Business Profile and its places (triggers on our own network tables; NO trigger on pos_tenants,
--    so a changed business phone reaches the market the next time the shop page is opened or saved);
-- 3. fills shops that already exist from their Business Profile once, keeping an old market value wherever the Business Profile has none yet.
DROP FUNCTION IF EXISTS market_save_profile(text, text, text, text, text, text, text, numeric, numeric, boolean, jsonb, text, boolean, boolean, text, boolean, numeric, text, boolean);

CREATE OR REPLACE FUNCTION _mkt_sync_trg() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  -- a problem on the market side must NEVER stop the owner saving My Business Profile
  BEGIN PERFORM _mkt_sync_identity(coalesce(NEW.tenant_id, OLD.tenant_id), false);
  EXCEPTION WHEN OTHERS THEN RAISE WARNING 'Umova Market profile refresh skipped: %', SQLERRM; END;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION _mkt_sync_trg() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS market_sync_from_profile ON network_business_profiles;
CREATE TRIGGER market_sync_from_profile AFTER INSERT OR UPDATE OR DELETE ON network_business_profiles FOR EACH ROW EXECUTE FUNCTION _mkt_sync_trg();
DROP TRIGGER IF EXISTS market_sync_from_places ON network_business_locations;
CREATE TRIGGER market_sync_from_places AFTER INSERT OR UPDATE OR DELETE ON network_business_locations FOR EACH ROW EXECUTE FUNCTION _mkt_sync_trg();

-- the shop page calls this when it opens, so a changed business phone or name is picked up without a trigger on the core tenants table
CREATE OR REPLACE FUNCTION market_refresh_profile() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('settings.manage', 'products.manage', 'sales.view', 'sales.create');
  v_me := _mkt_seller(); PERFORM _mkt_sync_identity(v_me, false);
  RETURN jsonb_build_object('ok', true);
END $$;
DO $$ BEGIN REVOKE ALL ON FUNCTION market_refresh_profile() FROM PUBLIC, anon; GRANT EXECUTE ON FUNCTION market_refresh_profile() TO authenticated; END $$;

SELECT _mkt_sync_identity(tenant_id, true) FROM market_seller_profiles;
