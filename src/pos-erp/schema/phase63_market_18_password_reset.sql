-- 0018 Forgotten-password reset by a 6-digit code sent to the phone number the shopper gave with their ID (SMS or WhatsApp).
-- The code is sent by the Edge Function supabase/functions/id-reset (it holds the provider keys and the service-role key; none of that is ever in the app).
-- These functions are for that Edge Function ONLY: they are granted to service_role, never to the app roles.
--  * a code is valid for 10 minutes and works once
--  * at most 3 codes per ID number per hour
--  * at most 5 wrong tries per code, then it is dead
--  * only the hash of the code is stored
-- Safe to re-run. Needs 0017 (market_buyer_identity).

CREATE TABLE IF NOT EXISTS market_password_resets (
  id          bigserial PRIMARY KEY,
  user_id     uuid NOT NULL,
  code_hash   text NOT NULL,
  expires_at  timestamptz NOT NULL,
  attempts    int NOT NULL DEFAULT 0,
  used_at     timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS market_password_resets_user ON market_password_resets (user_id, created_at DESC);
ALTER TABLE market_password_resets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_password_resets FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION _mkt_code_hash(p_user uuid, p_code text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT encode(sha256(convert_to(p_user::text || ':' || coalesce(p_code, ''), 'UTF8')), 'hex') $$;

-- start a reset: returns {user_id, phone} for the Edge Function to send the code to, or NULL when there is nothing to send (unknown ID, or too many codes already)
CREATE OR REPLACE FUNCTION _mkt_reset_request(p_id_number text, p_code text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE i market_buyer_identity; v_id text := regexp_replace(coalesce(p_id_number, ''), '[\s-]', '', 'g');
BEGIN
  IF p_code !~ '^[0-9]{6}$' THEN RAISE EXCEPTION 'bad code' USING ERRCODE = '22023'; END IF;
  SELECT * INTO i FROM market_buyer_identity WHERE id_number = v_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF (SELECT count(*) FROM market_password_resets WHERE user_id = i.user_id AND created_at > now() - interval '1 hour') >= 3 THEN RETURN NULL; END IF;
  UPDATE market_password_resets SET used_at = now() WHERE user_id = i.user_id AND used_at IS NULL;     -- an older code stops working
  INSERT INTO market_password_resets (user_id, code_hash, expires_at) VALUES (i.user_id, _mkt_code_hash(i.user_id, p_code), now() + interval '10 minutes');
  RETURN jsonb_build_object('user_id', i.user_id, 'phone', i.phone);
END $$;

-- check a code: returns the user id when it is right (and burns it), else NULL. Wrong tries are counted per code.
CREATE OR REPLACE FUNCTION _mkt_reset_verify(p_id_number text, p_code text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE i market_buyer_identity; r market_password_resets; v_id text := regexp_replace(coalesce(p_id_number, ''), '[\s-]', '', 'g');
BEGIN
  SELECT * INTO i FROM market_buyer_identity WHERE id_number = v_id;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO r FROM market_password_resets WHERE user_id = i.user_id AND used_at IS NULL AND expires_at > now() ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  UPDATE market_password_resets SET attempts = attempts + 1 WHERE id = r.id;
  IF r.attempts >= 5 THEN UPDATE market_password_resets SET used_at = now() WHERE id = r.id; RETURN NULL; END IF;
  IF r.code_hash <> _mkt_code_hash(i.user_id, p_code) THEN RETURN NULL; END IF;
  UPDATE market_password_resets SET used_at = now() WHERE id = r.id;
  RETURN i.user_id;
END $$;

REVOKE ALL ON FUNCTION _mkt_code_hash(uuid, text), _mkt_reset_request(text, text), _mkt_reset_verify(text, text) FROM PUBLIC, anon, authenticated;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    GRANT EXECUTE ON FUNCTION _mkt_reset_request(text, text), _mkt_reset_verify(text, text) TO service_role;
  END IF;
END $$;
