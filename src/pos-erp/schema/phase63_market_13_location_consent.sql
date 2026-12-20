-- 0013_market_location_consent.sql   (Umova Market, maps step H: a record of when live location sharing started and stopped, and clean-up rules)
-- Run after 0012. Safe to run twice.
--
-- WHAT THIS ADDS
--   * A log of location sharing: WHO (role) shared for WHICH order, and WHEN it started and ended. It never holds a position.
--     Sharing only starts when the shop or the transporter taps "Share my location" (the app asks first); each start is recorded.
--   * The shopper of an order can read that log (so they can see when the vehicle was shared); the sharer can read it too.
--   * A clean-up function for the platform owner (NOT callable by the app): removes old live points and old log lines.
--     It does not run by itself. Run it on a schedule (for example Supabase pg_cron, once a day) or by hand.
-- Nothing here changes who may see a position (see 0010).

CREATE TABLE IF NOT EXISTS market_location_log (
  id bigserial PRIMARY KEY,
  order_id uuid NOT NULL,                      -- no foreign key on purpose: the record outlives the order's live data
  by_role text NOT NULL CHECK (by_role IN ('SELLER','TRANSPORTER')),
  actor_user uuid,
  event text NOT NULL CHECK (event IN ('STARTED','STOPPED_BY_SHARER','ENDED_WITH_ORDER','PURGED')),
  at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS market_location_log_order_idx ON market_location_log (order_id, at);
CREATE INDEX IF NOT EXISTS market_location_log_at_idx ON market_location_log (at);
ALTER TABLE market_location_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_location_log FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE market_location_log_id_seq FROM PUBLIC, anon, authenticated;

-- record a start when a first point is saved, and the end when the point is deleted (and why)
CREATE OR REPLACE FUNCTION _mkt_live_log() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE why text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO market_location_log (order_id, by_role, actor_user, event) VALUES (NEW.order_id, NEW.by_role, auth.uid(), 'STARTED');
    RETURN NEW;
  END IF;
  why := CASE coalesce(current_setting('umova.live_stop', true), '') WHEN 'manual' THEN 'STOPPED_BY_SHARER' WHEN 'purge' THEN 'PURGED' ELSE 'ENDED_WITH_ORDER' END;
  INSERT INTO market_location_log (order_id, by_role, actor_user, event) VALUES (OLD.order_id, OLD.by_role, auth.uid(), why);
  RETURN OLD;
END $$;
REVOKE ALL ON FUNCTION _mkt_live_log() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS market_live_log_ins ON market_delivery_live;
CREATE TRIGGER market_live_log_ins AFTER INSERT ON market_delivery_live FOR EACH ROW EXECUTE FUNCTION _mkt_live_log();
DROP TRIGGER IF EXISTS market_live_log_del ON market_delivery_live;
CREATE TRIGGER market_live_log_del AFTER DELETE ON market_delivery_live FOR EACH ROW EXECUTE FUNCTION _mkt_live_log();

-- stopping on purpose is told apart from the order simply ending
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
  PERFORM set_config('umova.live_stop', 'manual', true);
  DELETE FROM market_delivery_live WHERE order_id = o.id;
  PERFORM set_config('umova.live_stop', '', true);
  RETURN jsonb_build_object('ok', true);
END $$;
REVOKE ALL ON FUNCTION market_stop_sharing_location(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION market_stop_sharing_location(uuid) TO authenticated;

-- who shared for this order and when (no positions). The shopper, the shop and the assigned transporter of THIS order only.
CREATE OR REPLACE FUNCTION market_location_log(p_order_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_tenant uuid := get_current_tenant_id(); v_uid uuid := auth.uid(); v_ok boolean := false;
BEGIN
  IF v_tenant IS NOT NULL THEN
    PERFORM pos_require('sales.create');
    v_ok := EXISTS (SELECT 1 FROM market_orders WHERE id = p_order_id AND seller_tenant = v_tenant);
  ELSIF v_uid IS NOT NULL THEN
    v_ok := EXISTS (SELECT 1 FROM market_orders o WHERE o.id = p_order_id AND (o.buyer_id = _mkt_buyer()
              OR o.transporter_id IN (SELECT t.id FROM market_transporters t WHERE t.user_id = v_uid)));
  END IF;
  IF NOT v_ok THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('ok', true, 'items', coalesce((SELECT jsonb_agg(jsonb_build_object('by', lower(l.by_role), 'event', l.event, 'at', l.at) ORDER BY l.at, l.id)
                                                            FROM market_location_log l WHERE l.order_id = p_order_id), '[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION market_location_log(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION market_location_log(uuid) TO authenticated;

-- clean-up for the platform owner (service role / pg_cron / SQL editor). NOT granted to the app.
CREATE OR REPLACE FUNCTION market_purge_location_data(p_live_hours integer DEFAULT 24, p_log_days integer DEFAULT 180) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_live integer; v_log integer;
BEGIN
  p_live_hours := greatest(coalesce(p_live_hours, 24), 1); p_log_days := greatest(coalesce(p_log_days, 180), 30);
  PERFORM set_config('umova.live_stop', 'purge', true);
  DELETE FROM market_delivery_live WHERE updated_at < now() - make_interval(hours => p_live_hours);
  GET DIAGNOSTICS v_live = ROW_COUNT;
  PERFORM set_config('umova.live_stop', '', true);
  DELETE FROM market_location_log WHERE at < now() - make_interval(days => p_log_days);
  GET DIAGNOSTICS v_log = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'live_points_removed', v_live, 'log_lines_removed', v_log);
END $$;
REVOKE ALL ON FUNCTION market_purge_location_data(integer, integer) FROM PUBLIC, anon, authenticated;
