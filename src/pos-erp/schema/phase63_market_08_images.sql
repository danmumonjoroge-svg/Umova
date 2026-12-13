-- Umova Market 0008: product photos.
-- Photos live in a public Supabase Storage bucket 'market-images', one folder per shop. The folder is the shop's PUBLIC id (never the tenant id),
-- so a photo address reveals nothing about the business. A shop can only write inside its own folder; the link from a product to its photo is
-- made by market_set_listing_image, which accepts only an address inside that folder. Limits: 2 MB, jpeg/png/webp.
-- The storage part runs only where Supabase Storage exists (it is skipped on a plain Postgres); the function part always runs.

CREATE OR REPLACE FUNCTION _mkt_my_folder() RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT public_id::text FROM market_seller_profiles WHERE tenant_id = get_current_tenant_id()
$$;
REVOKE ALL ON FUNCTION _mkt_my_folder() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION _mkt_my_folder() TO authenticated;   -- needed by the storage policies below; it returns only the caller's own shop folder

CREATE OR REPLACE FUNCTION market_set_listing_image(p_listing_id uuid, p_url text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_pub uuid; v_url text := nullif(btrim(coalesce(p_url, '')), '');
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _mkt_seller();
  SELECT public_id INTO v_pub FROM market_seller_profiles WHERE tenant_id = v_me;
  IF v_pub IS NULL THEN RAISE EXCEPTION 'Set up your market shop first.' USING ERRCODE = 'P0413'; END IF;
  IF v_url IS NOT NULL AND v_url !~ ('^https://[A-Za-z0-9.-]+/storage/v1/object/public/market-images/' || v_pub::text || '/[A-Za-z0-9._-]{1,120}\.(jpg|jpeg|png|webp)$') THEN
    RAISE EXCEPTION 'That picture is not in your shop folder.' USING ERRCODE = '22023'; END IF;
  UPDATE market_listings SET image_url = v_url, updated_at = now() WHERE id = p_listing_id AND tenant_id = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found.' USING ERRCODE = 'P0404'; END IF;
  RETURN jsonb_build_object('ok', true, 'image_url', v_url);
END $$;
DO $$ BEGIN
  REVOKE ALL ON FUNCTION market_set_listing_image(uuid, text) FROM PUBLIC, anon;
  GRANT EXECUTE ON FUNCTION market_set_listing_image(uuid, text) TO authenticated;
END $$;

DO $$ BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL AND to_regclass('storage.objects') IS NOT NULL THEN
    INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      VALUES ('market-images', 'market-images', true, 2097152, ARRAY['image/jpeg', 'image/png', 'image/webp'])
      ON CONFLICT (id) DO UPDATE SET public = true, file_size_limit = 2097152, allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp'];
    DROP POLICY IF EXISTS market_images_insert ON storage.objects;
    DROP POLICY IF EXISTS market_images_update ON storage.objects;
    DROP POLICY IF EXISTS market_images_delete ON storage.objects;
    -- reading needs no policy: a public bucket serves files by address. Writing is limited to the shop's own folder.
    CREATE POLICY market_images_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'market-images' AND (storage.foldername(name))[1] = _mkt_my_folder());
    CREATE POLICY market_images_update ON storage.objects FOR UPDATE TO authenticated USING (bucket_id = 'market-images' AND (storage.foldername(name))[1] = _mkt_my_folder());
    CREATE POLICY market_images_delete ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'market-images' AND (storage.foldername(name))[1] = _mkt_my_folder());
  END IF;
END $$;
