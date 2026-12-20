-- 0017 Shopper sign-up with a National ID number (most shoppers have no email) and a first-time photo of the ID.
-- * Sign-in is ID number + password. The app turns the ID number into a private, never-mailed login name (see src/market/lib/idAccount.js);
--   Supabase email confirmation must therefore be OFF for this project (see README).
-- * market_buyer_identity holds the ID number, name, phone and the PATH of the ID photo. The table is locked (RLS, no policies, no grants).
--   Nobody but the shopper (masked) and Umova staff (service role / SQL) can ever read it. Sellers, other shoppers and the public never can.
-- * The ID photo goes to a PRIVATE storage bucket 'buyer-ids', each shopper's own folder only. There is no public address for it.
-- * Placing an order needs an identity on file that is PENDING or VERIFIED (a trigger, so it cannot be skipped from the app).
-- * Staff review (not granted to the app): market_admin_review_identity, market_admin_list_identities.
-- Safe to re-run.

CREATE TABLE IF NOT EXISTS market_buyer_identity (
  user_id        uuid PRIMARY KEY,
  id_number      text NOT NULL CHECK (id_number ~ '^[0-9]{7,8}$'),
  full_name      text NOT NULL CHECK (length(btrim(full_name)) BETWEEN 3 AND 80),
  phone          text NOT NULL CHECK (phone ~ '^(\+?254|0)[17][0-9]{8}$'),
  id_photo_path  text NOT NULL CHECK (length(id_photo_path) BETWEEN 10 AND 200),
  status         text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','VERIFIED','REJECTED')),
  reject_reason  text CHECK (reject_reason IS NULL OR length(reject_reason) <= 200),
  consent_at     timestamptz NOT NULL,
  submitted_at   timestamptz NOT NULL DEFAULT now(),
  reviewed_at    timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS market_buyer_identity_idno ON market_buyer_identity (id_number);
ALTER TABLE market_buyer_identity ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_buyer_identity FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION _mkt_mask_id(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN p IS NULL THEN NULL ELSE repeat('*', greatest(length(p) - 3, 0)) || right(p, 3) END $$;

-- the shopper sends the ID details once (and again only if staff rejected them)
CREATE OR REPLACE FUNCTION market_register_identity(p_id_number text, p_full_name text, p_phone text, p_photo_path text, p_consent boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid uuid := auth.uid(); v_id text := regexp_replace(coalesce(p_id_number, ''), '\s', '', 'g'); v_old market_buyer_identity;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Please sign in first.' USING ERRCODE = '42501'; END IF;
  IF p_consent IS DISTINCT FROM true THEN RAISE EXCEPTION 'Please agree that Umova may keep your ID details to check who you are.' USING ERRCODE = '22023'; END IF;
  IF v_id !~ '^[0-9]{7,8}$' THEN RAISE EXCEPTION 'The ID number should be 7 or 8 digits.' USING ERRCODE = '22023'; END IF;
  IF p_photo_path IS NULL OR p_photo_path NOT LIKE v_uid::text || '/%' OR p_photo_path !~ '^[0-9a-f-]{36}/[A-Za-z0-9._-]{1,120}\.(jpg|jpeg|png|webp)$' THEN
    RAISE EXCEPTION 'Upload a photo of your ID first.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_old FROM market_buyer_identity WHERE user_id = v_uid FOR UPDATE;
  IF FOUND AND v_old.status <> 'REJECTED' THEN RAISE EXCEPTION 'Your ID details are already with Umova (%).', lower(v_old.status) USING ERRCODE = 'P0409'; END IF;
  BEGIN
    INSERT INTO market_buyer_identity (user_id, id_number, full_name, phone, id_photo_path, status, consent_at)
    VALUES (v_uid, v_id, btrim(p_full_name), regexp_replace(coalesce(p_phone, ''), '[\s-]', '', 'g'), p_photo_path, 'PENDING', now())
    ON CONFLICT (user_id) DO UPDATE SET id_number = EXCLUDED.id_number, full_name = EXCLUDED.full_name, phone = EXCLUDED.phone, id_photo_path = EXCLUDED.id_photo_path,
      status = 'PENDING', reject_reason = NULL, consent_at = now(), submitted_at = now(), reviewed_at = NULL;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'This ID number is already registered. Sign in with it instead.' USING ERRCODE = 'P0409';
  WHEN check_violation THEN
    RAISE EXCEPTION 'Please check the name and the phone number (for example 0712 345 678).' USING ERRCODE = '22023';
  END;
  RETURN jsonb_build_object('ok', true, 'status', 'PENDING');
END $$;

-- the shopper's own status; the ID number comes back masked, the photo path never
CREATE OR REPLACE FUNCTION market_my_identity() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_uid uuid := auth.uid(); i market_buyer_identity;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Please sign in first.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO i FROM market_buyer_identity WHERE user_id = v_uid;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'NONE'); END IF;
  RETURN jsonb_build_object('status', i.status, 'id_masked', _mkt_mask_id(i.id_number), 'full_name', i.full_name, 'phone', i.phone, 'reject_reason', i.reject_reason, 'submitted_at', i.submitted_at);
END $$;

-- no order without an identity on file (pending is enough: staff check within a day; rejected is not)
CREATE OR REPLACE FUNCTION _mkt_order_needs_identity() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM market_buyer_identity WHERE user_id = NEW.buyer_id AND status IN ('PENDING', 'VERIFIED')) THEN
    RAISE EXCEPTION 'Add your ID number and a photo of your ID in Account before you order.' USING ERRCODE = 'P0415';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS _mkt_order_needs_identity ON market_orders;
CREATE TRIGGER _mkt_order_needs_identity BEFORE INSERT ON market_orders FOR EACH ROW EXECUTE FUNCTION _mkt_order_needs_identity();

-- STAFF ONLY (not granted to the app): review, and list what is waiting
CREATE OR REPLACE FUNCTION market_admin_review_identity(p_user uuid, p_status text, p_reason text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_status NOT IN ('VERIFIED', 'REJECTED') THEN RAISE EXCEPTION 'Status must be VERIFIED or REJECTED.' USING ERRCODE = '22023'; END IF;
  IF p_status = 'REJECTED' AND nullif(btrim(coalesce(p_reason, '')), '') IS NULL THEN RAISE EXCEPTION 'Give the shopper a reason.' USING ERRCODE = '22023'; END IF;
  UPDATE market_buyer_identity SET status = p_status, reject_reason = CASE WHEN p_status = 'REJECTED' THEN left(btrim(p_reason), 200) END, reviewed_at = now() WHERE user_id = p_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'No such shopper.' USING ERRCODE = 'P0404'; END IF;
  RETURN jsonb_build_object('ok', true);
END $$;
CREATE OR REPLACE FUNCTION market_admin_list_identities(p_status text DEFAULT 'PENDING') RETURNS TABLE (user_id uuid, id_number text, full_name text, phone text, id_photo_path text, submitted_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$ SELECT user_id, id_number, full_name, phone, id_photo_path, submitted_at FROM market_buyer_identity WHERE status = p_status ORDER BY submitted_at LIMIT 200 $$;

REVOKE ALL ON FUNCTION market_register_identity(text, text, text, text, boolean), market_my_identity(), _mkt_order_needs_identity(), market_admin_review_identity(uuid, text, text), market_admin_list_identities(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION market_register_identity(text, text, text, text, boolean), market_my_identity() TO authenticated;

-- private bucket for the ID photos (only where Supabase Storage exists): a shopper can add files to their own folder only; nobody can read them through the app
DO $$ BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL AND to_regclass('storage.objects') IS NOT NULL THEN
    INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      VALUES ('buyer-ids', 'buyer-ids', false, 3145728, ARRAY['image/jpeg', 'image/png', 'image/webp'])
      ON CONFLICT (id) DO UPDATE SET public = false, file_size_limit = 3145728, allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp'];
    DROP POLICY IF EXISTS buyer_ids_insert ON storage.objects;
    CREATE POLICY buyer_ids_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'buyer-ids' AND (storage.foldername(name))[1] = auth.uid()::text);
  END IF;
END $$;
