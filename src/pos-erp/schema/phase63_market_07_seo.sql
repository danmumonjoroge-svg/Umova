-- Umova Market 0007: the list of PUBLIC pages, for the sitemap. Read-only, public-safe.
-- Returns only ids, titles/names and the time of last change of listings and shops that are already visible to every shopper
-- (the same test as search: _mkt_visible). No stock, cost, SKU, price list, address words or coordinates.
-- A product is identified by its listing id, a shop by its public id, exactly as on the public pages.
CREATE OR REPLACE FUNCTION market_sitemap_data(p_limit integer DEFAULT 5000) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_lim integer := least(greatest(coalesce(p_limit, 5000), 1), 20000);
BEGIN
  RETURN jsonb_build_object('ok', true,
    'listings', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'at', x.updated_at) ORDER BY x.updated_at DESC)
        FROM (SELECT l.id, l.title, l.updated_at FROM market_listings l WHERE l.is_published AND _mkt_visible(l.id) ORDER BY l.updated_at DESC LIMIT v_lim) x), '[]'::jsonb),
    'shops', coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.public_id, 'name', s.display_name, 'at', s.updated_at) ORDER BY s.updated_at DESC)
        FROM (SELECT public_id, display_name, updated_at FROM market_seller_profiles WHERE is_public AND status = 'ACTIVE' ORDER BY updated_at DESC LIMIT v_lim) s), '[]'::jsonb));
END $$;
DO $$ BEGIN
  REVOKE ALL ON FUNCTION market_sitemap_data(integer) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION market_sitemap_data(integer) TO anon, authenticated;
END $$;
