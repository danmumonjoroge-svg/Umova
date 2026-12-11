-- phase55_network_catalogue.sql   (Umova Supply Chain Network, Phase 2: shared product catalogue and discovery)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read "BEFORE YOU RUN" first.
-- Blueprint: NETWORK_EXPANSION_PHASE1_AUDIT.md, Section 4 (catalogue), 7.3 to 7.5 (tables, functions), 7.9 (indexes).
--
-- WHAT IT DOES
--   Gives the network ONE shared description of "what a product is" (brand, name, variant, pack size, unit, barcode, category),
--   so offers from different sellers of the same product can be found and compared together.
--   Three layers stay separate (blueprint 4.1):
--     1. shared product identity  -> network_products (+ brands, barcodes, categories, units)      NEW, holds no seller-private data
--     2. the seller's offer       -> network_offers                                                  EXISTING, gets one new column
--     3. the seller's private records -> lb_products, lb_inventory ...                               UNTOUCHED, never exposed
--   * 6 new tables + 1 sequence. All are locked exactly like the phase36 tables: RLS on, no policies, no grants.
--   * network_offers gets ONE new nullable column, network_product_id. Offers without it keep working in the business channel.
--   * network_publish_offer, network_my_offers and network_search_offers are REPLACED by versions with extra optional trailing
--     parameters / output fields. Existing calls (10-argument publish, 0 to 5-argument search) keep working unchanged.
--   * Search now filters on the SERVER by brand, supplier, shared product, global category, "in stock" and "can order now"
--     (these were filters on the phone after paging, which could hide matches on later pages).
--   * Barcode search now also matches shared GTIN barcodes and the seller's carton / pack barcodes (lb_product_barcodes).
--
-- DECISIONS BUILT IN (change them in one place if the owner decides otherwise)
--   D2  Option A: a seller who proposes a product creates it as PENDING_REVIEW and can link and sell it at once in the business
--       channel. Staff clean up later. Option B (only approved products linkable) = make _net_catalogue_requires_approval() return true.
--   Catalogue review today is done by staff with the internal helpers _net_catalogue_approve / _net_catalogue_reject, run from the SQL
--   editor with the service role. There is NO platform-admin identity yet (blueprint 7.7, Phase 3A), so there are no network_admin_*
--   API functions in this file on purpose: nothing here lets an ordinary business approve its own product.
--   Merge / unmerge, brand aliases and buyer product mapping are NOT in this file (admin identity and Phase 6 respectively).
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * It does not change any order, price calculation, reservation, delivery fee, ERP or accounting behaviour.
--   * Price breaks, validity dates and comparison by quantity are Phase 3 (phase56).
--   * Only valid GTINs (8, 12, 13, 14 digits with a correct check digit) are stored as shared barcodes. Internal shelf labels and
--     codes with a bad check digit are NOT globally unique (blueprint A.7.3-K), so they never auto-link across sellers: they are
--     kept only inside the review item for staff.
--   * One sell unit of an offer is assumed to be ONE shared pack. Cost per base unit uses that assumption until sell-unit mapping
--     (blueprint 4.5, units_per_sell_unit) is added in phase56.
--
-- PERMISSIONS (existing keys only, checked with pos_require; no new keys)
--   propose / link / request a change .... products.manage
--   browse the shared catalogue .......... products.manage | purchases.create | inventory.view
--   my unlinked offers worklist .......... products.manage | inventory.view
--
-- ERROR CODES  (continues phase36: 42501 not allowed / not found, 22023 bad input, P0409 reference reused)
--   P0418 catalogue conflict (you already sell this shared product from another item)
--
-- BEFORE YOU RUN (staging only)
--   1. phase28, phase35 and phase36_network.sql must already be on the database (this file stops if not).
--   2. Optional: extension pg_trgm. If it can be created, duplicate-candidate detection is switched on; if not, it is skipped silently.
--   3. Run this file once. Safe to run twice. Do NOT re-run phase36_network.sql afterwards: it would bring back the old 10-argument
--      publish and 5-argument search and make calls ambiguous. If that happens, simply run this file again.
-- ROLLBACK
--   Put back the phase36 versions of network_publish_offer, network_my_offers, network_search_offers (re-run phase36 after dropping the
--   new signatures), then:  ALTER TABLE network_offers DROP COLUMN network_product_id;
--   DROP TABLE network_catalogue_reviews, network_product_barcodes, network_products, network_brands, network_units, network_categories;
--   DROP SEQUENCE network_product_seq;  DROP FUNCTION the new network_* / _net_* functions listed in the grants section.
--   Existing offers, orders and every lb_* table are unaffected.

DO $$ BEGIN
  IF to_regclass('public.network_offers') IS NULL OR to_regprocedure('_net_me()') IS NULL
     OR to_regprocedure('pos_require(text[])') IS NULL OR to_regprocedure('_pos_claim_op(text,text,text)') IS NULL THEN
    RAISE EXCEPTION 'phase55 needs phase28, phase35 and phase36_network.sql first.';
  END IF;
  BEGIN
    CREATE EXTENSION IF NOT EXISTS pg_trgm;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'pg_trgm is not available: duplicate-candidate detection is switched off (exact checks still work).';
  END;
END $$;

-- ============================================================ tables ============================================================

CREATE SEQUENCE IF NOT EXISTS network_product_seq;

CREATE TABLE IF NOT EXISTS network_categories (               -- global category tree, curated by staff (replaces free-text per-business categories)
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id  uuid REFERENCES network_categories(id),
  name       text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 80),
  slug       text NOT NULL UNIQUE,
  sort_order integer NOT NULL DEFAULT 100,
  status     text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','HIDDEN'))
);

CREATE TABLE IF NOT EXISTS network_units (                    -- global units; one base per dimension
  code           text PRIMARY KEY,
  name           text NOT NULL,
  dimension      text NOT NULL CHECK (dimension IN ('MASS','VOLUME','COUNT','LENGTH','AREA')),
  to_base_factor numeric NOT NULL CHECK (to_base_factor > 0)   -- MASS base g, VOLUME base ml, COUNT base piece, LENGTH base mm
);

CREATE TABLE IF NOT EXISTS network_brands (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name              text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 80),
  name_normalised   text NOT NULL,
  status            text NOT NULL DEFAULT 'PENDING_REVIEW' CHECK (status IN ('PENDING_REVIEW','ACTIVE','REJECTED','MERGED')),
  created_by_tenant uuid,
  created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS network_brands_norm_uq ON network_brands (name_normalised) WHERE status IN ('PENDING_REVIEW','ACTIVE');

CREATE TABLE IF NOT EXISTS network_products (                 -- shared identity: NO sku, cost, price, stock, supplier or customer data
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  network_code        text NOT NULL UNIQUE DEFAULT ('NP-' || lpad(nextval('network_product_seq')::text, 6, '0')),
  brand_id            uuid NOT NULL REFERENCES network_brands(id),   -- "Generic / Unbranded" is a real row, never null
  name                text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 160),   -- canonical, WITHOUT brand and pack size
  variant             text,
  net_content_qty     numeric CHECK (net_content_qty IS NULL OR net_content_qty > 0),
  net_content_unit    text REFERENCES network_units(code),
  pack_type           text NOT NULL DEFAULT 'UNIT' CHECK (pack_type IN ('UNIT','CARTON','BALE','CRATE','SACK','OTHER')),
  units_per_pack      numeric NOT NULL DEFAULT 1 CHECK (units_per_pack > 0),
  base_product_id     uuid REFERENCES network_products(id),
  category_id         uuid REFERENCES network_categories(id),
  description         text,
  image_url           text,
  identity_key        text NOT NULL,                              -- exact-identity fingerprint, see _net_identity_key
  status              text NOT NULL DEFAULT 'PENDING_REVIEW' CHECK (status IN ('PENDING_REVIEW','ACTIVE','REJECTED','MERGED','RETIRED')),
  merged_into_id      uuid REFERENCES network_products(id),
  created_by_tenant   uuid,
  created_at          timestamptz NOT NULL DEFAULT now(),
  reviewed_by         uuid,
  reviewed_at         timestamptz,
  updated_at          timestamptz NOT NULL DEFAULT now(),
  CHECK ((net_content_qty IS NULL) = (net_content_unit IS NULL))
);
-- two live products can never share one identity ("same brand + name + variant + content + pack type + units per pack")
CREATE UNIQUE INDEX IF NOT EXISTS network_products_identity_uq ON network_products (identity_key) WHERE status IN ('PENDING_REVIEW','ACTIVE');
CREATE INDEX IF NOT EXISTS network_products_category_idx ON network_products (category_id) WHERE status IN ('PENDING_REVIEW','ACTIVE');
CREATE INDEX IF NOT EXISTS network_products_brand_idx ON network_products (brand_id) WHERE status IN ('PENDING_REVIEW','ACTIVE');
DO $$ BEGIN
  IF to_regprocedure('similarity(text,text)') IS NOT NULL THEN
    EXECUTE 'CREATE INDEX IF NOT EXISTS network_products_name_trgm ON network_products USING gin (lower(name) gin_trgm_ops)';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS network_product_barcodes (         -- valid GTINs only (see header); one active barcode identifies at most one product
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  network_product_id uuid NOT NULL REFERENCES network_products(id),
  barcode_raw        text NOT NULL,
  barcode_normalised text NOT NULL CHECK (barcode_normalised ~ '^[0-9]{14}$'),    -- canonical GTIN-14
  barcode_type       text NOT NULL DEFAULT 'UNIT' CHECK (barcode_type IN ('UNIT','CARTON','INNER_PACK','OTHER')),
  pack_quantity      numeric NOT NULL DEFAULT 1 CHECK (pack_quantity > 0),
  status             text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','INACTIVE')),
  created_by_tenant  uuid,
  created_at         timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS network_product_barcodes_active_uq ON network_product_barcodes (barcode_normalised) WHERE status = 'ACTIVE';
CREATE INDEX IF NOT EXISTS network_product_barcodes_product_idx ON network_product_barcodes (network_product_id);

CREATE TABLE IF NOT EXISTS network_catalogue_reviews (        -- the staff work queue (blueprint 4.8)
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind               text NOT NULL CHECK (kind IN ('NEW_PRODUCT','DUPLICATE_CANDIDATE','BARCODE_CONFLICT','CHANGE_REQUEST','BRAND_PROPOSAL')),
  status             text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','RESOLVED','DISMISSED')),
  product_id         uuid REFERENCES network_products(id),
  related_product_id uuid REFERENCES network_products(id),
  payload            jsonb NOT NULL DEFAULT '{}',
  raised_by_tenant   uuid,
  resolved_by        uuid,
  resolved_at        timestamptz,
  note               text,
  created_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS network_catalogue_reviews_queue_idx ON network_catalogue_reviews (status, kind);

-- offers get ONE new nullable link to the shared product
ALTER TABLE network_offers ADD COLUMN IF NOT EXISTS network_product_id uuid REFERENCES network_products(id);
CREATE INDEX IF NOT EXISTS network_offers_product_idx ON network_offers (status, network_product_id) WHERE status = 'ACTIVE';
-- one offer per seller per shared product (blueprint 4.6 "Rule"); REMOVED offers do not count
CREATE UNIQUE INDEX IF NOT EXISTS network_offers_one_per_product_uq ON network_offers (tenant_id, network_product_id)
  WHERE network_product_id IS NOT NULL AND status <> 'REMOVED';

-- lock every new table exactly like phase36 (RLS on, no policies, no grants): only the functions below can reach them
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['network_categories','network_units','network_brands','network_products','network_product_barcodes','network_catalogue_reviews'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;
REVOKE ALL ON SEQUENCE network_product_seq FROM PUBLIC, anon, authenticated;

-- ============================================================ seed data (staff can edit later) ============================================================
INSERT INTO network_units (code, name, dimension, to_base_factor) VALUES
  ('g','Gram','MASS',1), ('kg','Kilogram','MASS',1000), ('ml','Millilitre','VOLUME',1), ('L','Litre','VOLUME',1000),
  ('pc','Piece','COUNT',1), ('dozen','Dozen','COUNT',12), ('m','Metre','LENGTH',1000), ('mm','Millimetre','LENGTH',1)
ON CONFLICT (code) DO NOTHING;

INSERT INTO network_categories (name, slug, sort_order) VALUES
  ('Food and staples','food-staples',10), ('Beverages','beverages',20), ('Household and cleaning','household-cleaning',30),
  ('Personal care','personal-care',40), ('Baby and health','baby-health',50), ('Hardware and building','hardware-building',60),
  ('Stationery and office','stationery-office',70), ('Electronics and accessories','electronics',80),
  ('Agrovet and farm inputs','agrovet',90), ('Other','other',999)
ON CONFLICT (slug) DO NOTHING;

INSERT INTO network_brands (name, name_normalised, status)
SELECT 'Generic / Unbranded', 'generic unbranded', 'ACTIVE'
WHERE NOT EXISTS (SELECT 1 FROM network_brands WHERE name_normalised = 'generic unbranded');

-- ============================================================ internal helpers (not callable from the API) ============================================================

-- Option A (D2): sellers may link products that are still PENDING_REVIEW. Return true for Option B.
CREATE OR REPLACE FUNCTION _net_catalogue_requires_approval() RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT false $$;

-- lower-case, letters and digits only, single spaces ("Cooking-Oil!!" and "cooking oil" are the same)
CREATE OR REPLACE FUNCTION _net_norm(p text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT btrim(regexp_replace(lower(coalesce(p, '')), '[^[:alnum:]]+', ' ', 'g')) $$;

-- Canonical GTIN-14 for an all-digit code of length 8, 12, 13 or 14 with a CORRECT check digit; otherwise NULL.
-- (UPC-A and EAN-13 of the same item therefore match. Internal labels never qualify.)
CREATE OR REPLACE FUNCTION _net_gtin14(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v text := regexp_replace(coalesce(p, ''), '\s', '', 'g'); g text; s integer := 0; i integer;
BEGIN
  IF v !~ '^[0-9]+$' OR length(v) NOT IN (8, 12, 13, 14) THEN RETURN NULL; END IF;
  g := lpad(v, 14, '0');
  FOR i IN 1..13 LOOP s := s + substr(g, i, 1)::integer * CASE WHEN i % 2 = 1 THEN 3 ELSE 1 END; END LOOP;
  IF ((10 - s % 10) % 10) <> substr(g, 14, 1)::integer THEN RETURN NULL; END IF;
  RETURN g;
END $$;

-- Barcode text as typed or scanned: trimmed, 3 to 48 characters of A-Z a-z 0-9 - _ .  (same rule as the app's isValidBarcode). NULL if not acceptable.
CREATE OR REPLACE FUNCTION _net_barcode_clean(p text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN btrim(coalesce(p, ''), E' \t\r\n') ~ '^[A-Za-z0-9._-]{3,48}$' THEN btrim(p, E' \t\r\n') END $$;

CREATE OR REPLACE FUNCTION _net_identity_key(p_brand uuid, p_name text, p_variant text, p_qty numeric, p_unit text, p_pack text, p_units numeric) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT concat_ws('|', p_brand::text, _net_norm(p_name), _net_norm(p_variant), coalesce(trim_scale(p_qty)::text, ''), coalesce(p_unit, ''), p_pack, trim_scale(p_units)::text)
$$;

-- The seller's OWN extra barcodes (carton / pack) live in lb_product_barcodes (scanner_schema.sql). That table may be absent on a
-- database, so these two helpers are created to match what is there.
DO $$ BEGIN
  IF to_regclass('public.lb_product_barcodes') IS NOT NULL THEN
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION _net_product_has_barcode(p_product uuid, p_code text) RETURNS boolean
      LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$
        SELECT EXISTS (SELECT 1 FROM lb_product_barcodes pb WHERE pb.product_id = p_product AND pb.status = 'ACTIVE' AND lower(pb.barcode) = lower(p_code))
      $b$ $f$;
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION _net_product_barcodes(p_product uuid) RETURNS text[]
      LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$
        SELECT coalesce(array_agg(DISTINCT x.code), '{}') FROM (
          SELECT p.barcode AS code FROM lb_products p WHERE p.id = p_product AND p.barcode IS NOT NULL
          UNION ALL SELECT pb.barcode FROM lb_product_barcodes pb WHERE pb.product_id = p_product AND pb.status = 'ACTIVE') x
      $b$ $f$;
  ELSE
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION _net_product_has_barcode(p_product uuid, p_code text) RETURNS boolean
      LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$ SELECT false $b$ $f$;
    EXECUTE $f$
      CREATE OR REPLACE FUNCTION _net_product_barcodes(p_product uuid) RETURNS text[]
      LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $b$
        SELECT coalesce(array_agg(p.barcode), '{}') FROM lb_products p WHERE p.id = p_product AND p.barcode IS NOT NULL
      $b$ $f$;
  END IF;
END $$;

-- One shared product as the app sees it (identity only; nothing seller-private exists on it to leak).
CREATE OR REPLACE FUNCTION _net_product_json(p_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object(
    'id', np.id, 'network_code', np.network_code, 'name', np.name, 'variant', np.variant,
    'brand_id', np.brand_id, 'brand', b.name, 'category_id', np.category_id, 'category', c.name,
    'net_content_qty', np.net_content_qty, 'net_content_unit', np.net_content_unit, 'pack_type', np.pack_type,
    'units_per_pack', np.units_per_pack, 'description', np.description, 'image_url', np.image_url, 'status', np.status,
    'barcodes', coalesce((SELECT jsonb_agg(bc.barcode_raw ORDER BY bc.barcode_raw) FROM network_product_barcodes bc
                          WHERE bc.network_product_id = np.id AND bc.status = 'ACTIVE'), '[]'::jsonb))
  FROM network_products np JOIN network_brands b ON b.id = np.brand_id LEFT JOIN network_categories c ON c.id = np.category_id
  WHERE np.id = p_id
$$;

-- Staff helpers (service role / SQL editor only; there is no admin identity yet, see header).
CREATE OR REPLACE FUNCTION _net_catalogue_approve(p_product uuid, p_note text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE network_products SET status = 'ACTIVE', reviewed_at = now(), updated_at = now() WHERE id = p_product AND status = 'PENDING_REVIEW';
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found or not waiting for review.' USING ERRCODE = '22023'; END IF;
  UPDATE network_brands SET status = 'ACTIVE' WHERE status = 'PENDING_REVIEW' AND id = (SELECT brand_id FROM network_products WHERE id = p_product);
  UPDATE network_catalogue_reviews SET status = 'RESOLVED', resolved_at = now(), note = p_note
   WHERE product_id = p_product AND kind = 'NEW_PRODUCT' AND status = 'OPEN';
END $$;

CREATE OR REPLACE FUNCTION _net_catalogue_reject(p_product uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Give a reason.' USING ERRCODE = '22023'; END IF;
  UPDATE network_products SET status = 'REJECTED', reviewed_at = now(), updated_at = now() WHERE id = p_product AND status IN ('PENDING_REVIEW','ACTIVE');
  IF NOT FOUND THEN RAISE EXCEPTION 'Product not found or already closed.' USING ERRCODE = '22023'; END IF;
  UPDATE network_product_barcodes SET status = 'INACTIVE' WHERE network_product_id = p_product;   -- frees the barcode for the right product
  UPDATE network_offers SET network_product_id = NULL WHERE network_product_id = p_product;       -- offers stay live in the business channel, unlinked
  UPDATE network_catalogue_reviews SET status = 'RESOLVED', resolved_at = now(), note = p_reason WHERE product_id = p_product AND status = 'OPEN';
END $$;

-- ============================================================ browse the shared catalogue ============================================================

CREATE OR REPLACE FUNCTION network_catalogue_lookups() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM pos_require('products.manage', 'purchases.create', 'inventory.view');
  PERFORM _net_me();
  RETURN jsonb_build_object(
    'categories', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'parent_id', c.parent_id, 'name', c.name) ORDER BY c.sort_order, c.name)
                            FROM network_categories c WHERE c.status = 'ACTIVE'), '[]'::jsonb),
    'units', coalesce((SELECT jsonb_agg(jsonb_build_object('code', u.code, 'name', u.name, 'dimension', u.dimension) ORDER BY u.dimension, u.to_base_factor)
                       FROM network_units u), '[]'::jsonb),
    'brands', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'pending', b.status = 'PENDING_REVIEW') ORDER BY b.name)
                        FROM network_brands b WHERE b.status IN ('ACTIVE','PENDING_REVIEW')), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION network_search_products(
  p_query text DEFAULT NULL, p_category_id uuid DEFAULT NULL, p_brand_id uuid DEFAULT NULL, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_q text := _net_norm(p_query); v_g text := _net_gtin14(btrim(coalesce(p_query, ''))); v_lim integer := least(greatest(coalesce(p_limit, 20), 1), 50); v_res jsonb;
BEGIN
  PERFORM pos_require('products.manage', 'purchases.create', 'inventory.view');
  v_me := _net_me();
  SELECT coalesce(jsonb_agg(prod ORDER BY ord_offers DESC, ord_name), '[]'::jsonb) INTO v_res FROM (
    SELECT _net_product_json(np.id) || jsonb_build_object(
             'offer_count', (SELECT count(*) FROM network_offers o JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
                             WHERE o.network_product_id = np.id AND o.status = 'ACTIVE' AND o.tenant_id <> v_me),
             'from_price', (SELECT min(o.network_price) FROM network_offers o JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
                            WHERE o.network_product_id = np.id AND o.status = 'ACTIVE' AND o.tenant_id <> v_me AND o.price_mode = 'SHOW'),
             'i_sell_it', EXISTS (SELECT 1 FROM network_offers o WHERE o.network_product_id = np.id AND o.tenant_id = v_me AND o.status <> 'REMOVED')) AS prod,
           (SELECT count(*) FROM network_offers o WHERE o.network_product_id = np.id AND o.status = 'ACTIVE' AND o.tenant_id <> v_me) AS ord_offers,
           lower(np.name) AS ord_name
    FROM network_products np JOIN network_brands b ON b.id = np.brand_id
    WHERE np.status IN ('PENDING_REVIEW','ACTIVE')
      AND (NOT _net_catalogue_requires_approval() OR np.status = 'ACTIVE')
      AND (p_category_id IS NULL OR np.category_id = p_category_id OR np.category_id IN (SELECT id FROM network_categories WHERE parent_id = p_category_id))
      AND (p_brand_id IS NULL OR np.brand_id = p_brand_id)
      AND (btrim(coalesce(p_query, '')) = '' OR (v_q <> '' AND position(v_q IN _net_norm(concat_ws(' ', b.name, np.name, np.variant))) > 0) OR lower(np.network_code) = lower(btrim(p_query))
           OR (v_g IS NOT NULL AND EXISTS (SELECT 1 FROM network_product_barcodes bc WHERE bc.network_product_id = np.id AND bc.status = 'ACTIVE' AND bc.barcode_normalised = v_g)))
    ORDER BY ord_offers DESC, lower(np.name)
    OFFSET greatest(coalesce(p_offset, 0), 0) LIMIT v_lim) q;
  RETURN v_res;
END $$;

CREATE OR REPLACE FUNCTION network_get_product(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v jsonb;
BEGIN
  PERFORM pos_require('products.manage', 'purchases.create', 'inventory.view');
  PERFORM _net_me();
  SELECT _net_product_json(np.id) INTO v FROM network_products np WHERE np.id = p_id AND np.status IN ('PENDING_REVIEW','ACTIVE');
  IF v IS NULL THEN RAISE EXCEPTION 'Product not found.' USING ERRCODE = '42501'; END IF;
  RETURN v;
END $$;

-- Is this barcode already in the shared catalogue? Exact match only (blueprint 4.3 step 2).
CREATE OR REPLACE FUNCTION network_match_barcode(p_barcode text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_clean text := _net_barcode_clean(p_barcode); v_g text; v_id uuid;
BEGIN
  PERFORM pos_require('products.manage', 'purchases.create', 'inventory.view');
  PERFORM _net_me();
  IF v_clean IS NULL THEN RAISE EXCEPTION 'That barcode is not valid. Use 3 to 48 letters, numbers, dashes or dots.' USING ERRCODE = '22023'; END IF;
  v_g := _net_gtin14(v_clean);
  IF v_g IS NULL THEN
    RETURN jsonb_build_object('barcode', v_clean, 'valid_gtin', false, 'product', NULL,
                              'note', 'This looks like an internal label, so it cannot be matched automatically. Search by name instead.');
  END IF;
  SELECT bc.network_product_id INTO v_id FROM network_product_barcodes bc JOIN network_products np ON np.id = bc.network_product_id
   WHERE bc.barcode_normalised = v_g AND bc.status = 'ACTIVE' AND np.status IN ('PENDING_REVIEW','ACTIVE');
  RETURN jsonb_build_object('barcode', v_clean, 'valid_gtin', true, 'product', CASE WHEN v_id IS NULL THEN NULL ELSE _net_product_json(v_id) END);
END $$;

-- ============================================================ propose a product (seller) ============================================================
-- Returns { status: CREATED | EXISTS | BARCODE_CONFLICT, product }. Never creates a second product with the same identity, and never
-- lets one barcode point at two products. A barcode conflict is recorded for staff and the existing product is returned.

CREATE OR REPLACE FUNCTION network_propose_product(
  p_client_reference text, p_name text, p_brand_name text DEFAULT NULL, p_variant text DEFAULT NULL,
  p_net_content_qty numeric DEFAULT NULL, p_net_content_unit text DEFAULT NULL, p_pack_type text DEFAULT 'UNIT', p_units_per_pack numeric DEFAULT 1,
  p_category_id uuid DEFAULT NULL, p_barcode text DEFAULT NULL, p_description text DEFAULT NULL, p_image_url text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_me uuid; v_prev jsonb; v_name text := btrim(coalesce(p_name, '')); v_brand_txt text := btrim(coalesce(p_brand_name, ''));
  v_variant text := nullif(btrim(coalesce(p_variant, '')), ''); v_pack text := coalesce(nullif(btrim(p_pack_type), ''), 'UNIT'); v_units numeric := coalesce(p_units_per_pack, 1);
  v_unit text := nullif(btrim(coalesce(p_net_content_unit, '')), ''); v_brand uuid; v_key text; v_existing uuid; v_new uuid;
  v_clean text; v_g text; v_bc_owner uuid; v_dup uuid; v_status text; v_result jsonb;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  IF length(v_name) < 2 OR length(v_name) > 160 THEN RAISE EXCEPTION 'Enter the product name (2 to 160 characters). Leave the brand and size out of it.' USING ERRCODE = '22023'; END IF;
  IF v_pack NOT IN ('UNIT','CARTON','BALE','CRATE','SACK','OTHER') THEN RAISE EXCEPTION 'Choose a valid pack type.' USING ERRCODE = '22023'; END IF;
  IF v_units <= 0 THEN RAISE EXCEPTION 'Units per pack must be more than zero.' USING ERRCODE = '22023'; END IF;
  IF (p_net_content_qty IS NULL) <> (v_unit IS NULL) THEN RAISE EXCEPTION 'Give both the size and its unit, or neither.' USING ERRCODE = '22023'; END IF;
  IF p_net_content_qty IS NOT NULL AND p_net_content_qty <= 0 THEN RAISE EXCEPTION 'The size must be more than zero.' USING ERRCODE = '22023'; END IF;
  IF v_unit IS NOT NULL AND NOT EXISTS (SELECT 1 FROM network_units WHERE code = v_unit) THEN RAISE EXCEPTION 'Unknown unit.' USING ERRCODE = '22023'; END IF;
  IF p_category_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM network_categories WHERE id = p_category_id AND status = 'ACTIVE') THEN RAISE EXCEPTION 'Unknown category.' USING ERRCODE = '22023'; END IF;
  IF v_brand_txt <> '' AND (length(v_brand_txt) < 2 OR length(v_brand_txt) > 80) THEN RAISE EXCEPTION 'Brand must be 2 to 80 characters, or leave it empty for unbranded.' USING ERRCODE = '22023'; END IF;
  IF nullif(btrim(coalesce(p_barcode, '')), '') IS NOT NULL THEN
    v_clean := _net_barcode_clean(p_barcode);
    IF v_clean IS NULL THEN RAISE EXCEPTION 'That barcode is not valid. Use 3 to 48 letters, numbers, dashes or dots.' USING ERRCODE = '22023'; END IF;
    v_g := _net_gtin14(v_clean);
  END IF;

  v_prev := _pos_claim_op('network_product', p_client_reference,
            md5(concat_ws('|', v_name, v_brand_txt, coalesce(v_variant, ''), coalesce(p_net_content_qty::text, ''), coalesce(v_unit, ''), v_pack, v_units::text,
                          coalesce(p_category_id::text, ''), coalesce(v_clean, ''), coalesce(btrim(p_description), ''), coalesce(btrim(p_image_url), ''))));
  IF v_prev IS NOT NULL THEN RETURN v_prev; END IF;

  -- brand: look it up WITHOUT creating anything yet (a rejected proposal must leave no brand behind); blank = Generic / Unbranded
  IF v_brand_txt = '' THEN
    SELECT id INTO v_brand FROM network_brands WHERE name_normalised = 'generic unbranded' AND status = 'ACTIVE';
  ELSE
    SELECT id INTO v_brand FROM network_brands WHERE name_normalised = _net_norm(v_brand_txt) AND status IN ('PENDING_REVIEW','ACTIVE');
  END IF;
  IF v_brand IS NOT NULL THEN v_key := _net_identity_key(v_brand, v_name, v_variant, p_net_content_qty, v_unit, v_pack, v_units); END IF;   -- a brand that does not exist yet cannot match anything

  -- a barcode that already belongs to a product
  IF v_g IS NOT NULL THEN
    SELECT bc.network_product_id INTO v_bc_owner FROM network_product_barcodes bc JOIN network_products np ON np.id = bc.network_product_id
     WHERE bc.barcode_normalised = v_g AND bc.status = 'ACTIVE' AND np.status IN ('PENDING_REVIEW','ACTIVE');
    IF v_bc_owner IS NOT NULL THEN
      IF v_key IS NOT NULL AND (SELECT identity_key FROM network_products WHERE id = v_bc_owner) = v_key THEN
        RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true, 'status', 'EXISTS', 'product', _net_product_json(v_bc_owner)));
      END IF;
      INSERT INTO network_catalogue_reviews (kind, product_id, payload, raised_by_tenant)
      VALUES ('BARCODE_CONFLICT', v_bc_owner, jsonb_build_object('barcode', v_clean, 'proposed', jsonb_build_object('name', v_name, 'brand', v_brand_txt, 'variant', v_variant,
              'net_content_qty', p_net_content_qty, 'net_content_unit', v_unit, 'pack_type', v_pack, 'units_per_pack', v_units)), v_me);
      RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', false, 'status', 'BARCODE_CONFLICT', 'product', _net_product_json(v_bc_owner),
              'message', 'This barcode is already registered to the product shown. Use it, or we will check the barcode.'));
    END IF;
  END IF;

  -- same identity already in the catalogue: use it, never create a twin
  IF v_key IS NOT NULL THEN
    SELECT id INTO v_existing FROM network_products WHERE identity_key = v_key AND status IN ('PENDING_REVIEW','ACTIVE');
    IF v_existing IS NOT NULL THEN
      RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true, 'status', 'EXISTS', 'product', _net_product_json(v_existing)));
    END IF;
  END IF;

  -- genuinely new: now it is safe to create the brand
  IF v_brand IS NULL AND v_brand_txt = '' THEN RAISE EXCEPTION 'The Generic / Unbranded entry is missing. Ask support.' USING ERRCODE = '22023'; END IF;
  IF v_brand IS NULL THEN
    BEGIN
      INSERT INTO network_brands (name, name_normalised, status, created_by_tenant) VALUES (v_brand_txt, _net_norm(v_brand_txt), 'PENDING_REVIEW', v_me) RETURNING id INTO v_brand;
      INSERT INTO network_catalogue_reviews (kind, payload, raised_by_tenant) VALUES ('BRAND_PROPOSAL', jsonb_build_object('brand_id', v_brand, 'name', v_brand_txt), v_me);
    EXCEPTION WHEN unique_violation THEN
      SELECT id INTO v_brand FROM network_brands WHERE name_normalised = _net_norm(v_brand_txt) AND status IN ('PENDING_REVIEW','ACTIVE');
    END;
  END IF;
  IF v_brand IS NULL THEN RAISE EXCEPTION 'Could not set the brand. Try again.' USING ERRCODE = '22023'; END IF;
  v_key := _net_identity_key(v_brand, v_name, v_variant, p_net_content_qty, v_unit, v_pack, v_units);

  v_status := 'PENDING_REVIEW';   -- under both options a new product starts in review; staff approve it
  BEGIN
    INSERT INTO network_products (brand_id, name, variant, net_content_qty, net_content_unit, pack_type, units_per_pack, category_id, description, image_url,
                                  identity_key, status, created_by_tenant)
    VALUES (v_brand, v_name, v_variant, p_net_content_qty, v_unit, v_pack, v_units, p_category_id, nullif(btrim(coalesce(p_description, '')), ''),
            nullif(btrim(coalesce(p_image_url, '')), ''), v_key, v_status, v_me) RETURNING id INTO v_new;
  EXCEPTION WHEN unique_violation THEN      -- someone proposed the very same product a moment ago
    SELECT id INTO v_existing FROM network_products WHERE identity_key = v_key AND status IN ('PENDING_REVIEW','ACTIVE');
    IF v_existing IS NULL THEN RAISE; END IF;
    RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true, 'status', 'EXISTS', 'product', _net_product_json(v_existing)));
  END;

  IF v_g IS NOT NULL THEN
    INSERT INTO network_product_barcodes (network_product_id, barcode_raw, barcode_normalised, barcode_type, created_by_tenant)
    VALUES (v_new, v_clean, v_g, CASE WHEN v_pack = 'CARTON' THEN 'CARTON' ELSE 'UNIT' END, v_me);
  END IF;
  INSERT INTO network_catalogue_reviews (kind, product_id, payload, raised_by_tenant)
  VALUES ('NEW_PRODUCT', v_new, jsonb_build_object('barcode_label_not_gtin', CASE WHEN v_clean IS NOT NULL AND v_g IS NULL THEN v_clean END), v_me);

  -- similar-looking product from the same brand: queue for staff (never merged automatically)
  IF to_regprocedure('similarity(text,text)') IS NOT NULL THEN
    EXECUTE 'SELECT id FROM network_products WHERE id <> $1 AND brand_id = $2 AND status IN (''PENDING_REVIEW'',''ACTIVE'') AND similarity(lower(name || '' '' || coalesce(variant, '''')), $3) >= 0.8 ORDER BY similarity(lower(name || '' '' || coalesce(variant, '''')), $3) DESC LIMIT 1'
      INTO v_dup USING v_new, v_brand, lower(v_name || ' ' || coalesce(v_variant, ''));
    IF v_dup IS NOT NULL THEN
      INSERT INTO network_catalogue_reviews (kind, product_id, related_product_id, payload, raised_by_tenant) VALUES ('DUPLICATE_CANDIDATE', v_new, v_dup, '{}', v_me);
    END IF;
  END IF;

  PERFORM _net_audit(v_me, 'NETWORK_PRODUCT_PROPOSED', 'network_products', v_new, jsonb_build_object('name', v_name, 'brand', v_brand_txt));
  v_result := jsonb_build_object('ok', true, 'status', 'CREATED', 'product', _net_product_json(v_new));
  RETURN _pos_finish_op(p_client_reference, v_result);
END $$;

-- ask staff to correct a shared product (sellers cannot edit shared identity themselves, blueprint 4.1 rule 2)
CREATE OR REPLACE FUNCTION network_request_product_change(p_product_id uuid, p_changes jsonb, p_reason text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_id uuid;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  IF jsonb_typeof(p_changes) IS DISTINCT FROM 'object' OR p_changes = '{}'::jsonb THEN RAISE EXCEPTION 'Say what should change.' USING ERRCODE = '22023'; END IF;
  IF length(p_changes::text) > 4000 THEN RAISE EXCEPTION 'That request is too long.' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM network_products WHERE id = p_product_id AND status IN ('PENDING_REVIEW','ACTIVE')) THEN RAISE EXCEPTION 'Product not found.' USING ERRCODE = '42501'; END IF;
  INSERT INTO network_catalogue_reviews (kind, product_id, payload, raised_by_tenant)
  VALUES ('CHANGE_REQUEST', p_product_id, jsonb_build_object('changes', p_changes, 'reason', nullif(btrim(coalesce(p_reason, '')), '')), v_me) RETURNING id INTO v_id;
  PERFORM _net_audit(v_me, 'NETWORK_PRODUCT_CHANGE_REQUESTED', 'network_products', p_product_id, NULL);
  RETURN jsonb_build_object('ok', true, 'review_id', v_id);
END $$;

-- ============================================================ link an offer to a shared product ============================================================

CREATE OR REPLACE FUNCTION network_link_offer_product(p_offer_id uuid, p_network_product_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_other uuid;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  IF NOT EXISTS (SELECT 1 FROM network_offers WHERE id = p_offer_id AND tenant_id = v_me AND status <> 'REMOVED') THEN RAISE EXCEPTION 'Offer not found.' USING ERRCODE = '42501'; END IF;
  IF p_network_product_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM network_products WHERE id = p_network_product_id AND status IN ('PENDING_REVIEW','ACTIVE')
                   AND (NOT _net_catalogue_requires_approval() OR status = 'ACTIVE')) THEN
      RAISE EXCEPTION 'That product is not available in the shared catalogue.' USING ERRCODE = '22023';
    END IF;
    SELECT id INTO v_other FROM network_offers WHERE tenant_id = v_me AND network_product_id = p_network_product_id AND status <> 'REMOVED' AND id <> p_offer_id;
    IF v_other IS NOT NULL THEN RAISE EXCEPTION 'You already sell this product from another item. Pause or remove that offer first.' USING ERRCODE = 'P0418'; END IF;
  END IF;
  UPDATE network_offers SET network_product_id = p_network_product_id, updated_at = now() WHERE id = p_offer_id AND tenant_id = v_me;
  PERFORM _net_audit(v_me, CASE WHEN p_network_product_id IS NULL THEN 'NETWORK_OFFER_UNLINKED' ELSE 'NETWORK_OFFER_LINKED' END, 'network_offers', p_offer_id,
                     jsonb_build_object('network_product_id', p_network_product_id));
  RETURN jsonb_build_object('ok', true);
END $$;

-- The seller's worklist: live offers not yet linked, each with a suggestion when a barcode already identifies a shared product.
-- Only ever returns the caller's own data. The suggestion is shown for the seller to CONFIRM (never auto-linked, blueprint 4.3).
CREATE OR REPLACE FUNCTION network_unlinked_offers() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('products.manage', 'inventory.view');
  v_me := _net_me();
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
             'offer_id', o.id, 'product_name', p.name, 'barcodes', to_jsonb(_net_product_barcodes(p.id)),
             'suggestion', (SELECT _net_product_json(bc.network_product_id)
                              FROM network_product_barcodes bc JOIN network_products np ON np.id = bc.network_product_id AND np.status IN ('PENDING_REVIEW','ACTIVE')
                             WHERE bc.status = 'ACTIVE' AND bc.barcode_normalised IN (SELECT _net_gtin14(x) FROM unnest(_net_product_barcodes(p.id)) x WHERE _net_gtin14(x) IS NOT NULL)
                               AND NOT EXISTS (SELECT 1 FROM network_offers o2 WHERE o2.tenant_id = v_me AND o2.network_product_id = bc.network_product_id AND o2.status <> 'REMOVED')
                             LIMIT 1)) ORDER BY p.name)
      FROM network_offers o JOIN lb_products p ON p.id = o.product_id AND p.tenant_id = v_me
     WHERE o.tenant_id = v_me AND o.status <> 'REMOVED' AND o.network_product_id IS NULL), '[]'::jsonb);
END $$;

-- ============================================================ offers: publish / my offers (replaced, backwards compatible) ============================================================

DROP FUNCTION IF EXISTS network_publish_offer(uuid, text, numeric, numeric, boolean, boolean, text[], integer, numeric, text);
CREATE OR REPLACE FUNCTION network_publish_offer(
  p_product_id uuid, p_price_mode text, p_network_price numeric, p_min_order_qty numeric, p_show_stock boolean,
  p_accept_new_buyers boolean, p_delivery_areas text[], p_delivery_days integer, p_delivery_fee numeric, p_notes text,
  p_network_product_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_id uuid; v_other uuid;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  IF p_price_mode NOT IN ('SHOW','REQUEST') THEN RAISE EXCEPTION 'Choose to show a price or to let buyers request one.' USING ERRCODE = '22023'; END IF;
  IF p_price_mode = 'SHOW' AND (p_network_price IS NULL OR p_network_price <= 0) THEN
    RAISE EXCEPTION 'Enter a price greater than zero, or choose "Request price".' USING ERRCODE = '22023';
  END IF;
  IF coalesce(p_min_order_qty, 1) <= 0 THEN RAISE EXCEPTION 'Minimum order must be more than zero.' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM lb_products WHERE id = p_product_id AND tenant_id = v_me AND is_active::text = 'active') THEN
    RAISE EXCEPTION 'Item not found in your business, or it is not active.' USING ERRCODE = '42501';
  END IF;
  IF p_network_product_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM network_products WHERE id = p_network_product_id AND status IN ('PENDING_REVIEW','ACTIVE')
                   AND (NOT _net_catalogue_requires_approval() OR status = 'ACTIVE')) THEN
      RAISE EXCEPTION 'That product is not available in the shared catalogue.' USING ERRCODE = '22023';
    END IF;
    SELECT id INTO v_other FROM network_offers WHERE tenant_id = v_me AND network_product_id = p_network_product_id AND status <> 'REMOVED' AND product_id <> p_product_id;
    IF v_other IS NOT NULL THEN RAISE EXCEPTION 'You already sell this product from another item. Pause or remove that offer first.' USING ERRCODE = 'P0418'; END IF;
  END IF;
  INSERT INTO network_offers (tenant_id, product_id, status, price_mode, network_price, min_order_qty, show_stock, accept_new_buyers,
                              delivery_areas, delivery_days, delivery_fee, notes, created_by, network_product_id)
  VALUES (v_me, p_product_id, 'ACTIVE', p_price_mode, CASE WHEN p_price_mode = 'SHOW' THEN p_network_price END, coalesce(p_min_order_qty, 1),
          coalesce(p_show_stock, false), coalesce(p_accept_new_buyers, true), coalesce(p_delivery_areas, '{}'), p_delivery_days,
          coalesce(p_delivery_fee, 0), nullif(btrim(p_notes), ''), _net_staff(), p_network_product_id)
  ON CONFLICT (tenant_id, product_id) DO UPDATE SET
    status = CASE WHEN network_offers.status = 'REMOVED' THEN 'ACTIVE' ELSE network_offers.status END,   -- editing a PAUSED offer keeps it paused; republishing a REMOVED one makes it live
    price_mode = EXCLUDED.price_mode, network_price = EXCLUDED.network_price, min_order_qty = EXCLUDED.min_order_qty,
    show_stock = EXCLUDED.show_stock, accept_new_buyers = EXCLUDED.accept_new_buyers, delivery_areas = EXCLUDED.delivery_areas,
    delivery_days = EXCLUDED.delivery_days, delivery_fee = EXCLUDED.delivery_fee, notes = EXCLUDED.notes, updated_at = now(),
    network_product_id = coalesce(EXCLUDED.network_product_id, network_offers.network_product_id)       -- editing without choosing keeps the existing link
  RETURNING id INTO v_id;
  PERFORM _net_audit(v_me, 'NETWORK_OFFER_PUBLISHED', 'network_offers', v_id,
                     jsonb_build_object('product_id', p_product_id, 'price_mode', p_price_mode, 'network_price', p_network_price, 'network_product_id', p_network_product_id));
  RETURN jsonb_build_object('ok', true, 'offer_id', v_id);
END $$;

CREATE OR REPLACE FUNCTION network_my_offers() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('products.manage', 'inventory.view');
  v_me := _net_me();
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'offer_id', o.id, 'product_id', o.product_id, 'product_name', p.name, 'image_url', p.image_url, 'status', o.status,
      'price_mode', o.price_mode, 'network_price', o.network_price, 'min_order_qty', o.min_order_qty, 'show_stock', o.show_stock,
      'accept_new_buyers', o.accept_new_buyers, 'delivery_areas', o.delivery_areas, 'delivery_days', o.delivery_days,
      'delivery_fee', o.delivery_fee, 'notes', o.notes, 'updated_at', o.updated_at,
      'network_product_id', o.network_product_id, 'catalogue', CASE WHEN o.network_product_id IS NULL THEN NULL ELSE _net_product_json(o.network_product_id) END) ORDER BY p.name)
    FROM network_offers o JOIN lb_products p ON p.id = o.product_id WHERE o.tenant_id = v_me AND o.status <> 'REMOVED'), '[]'::jsonb);
END $$;

-- ============================================================ find stock (replaced: server-side filters, shared product fields) ============================================================
-- Same privacy as before: SECURITY DEFINER reads the supplier's rows but returns ONLY approved fields (no SKU, cost, selling price,
-- exact stock, customers). The "in stock" filter uses only what the supplier chose to show: a supplier who hides stock is never
-- filtered out by it, so the filter cannot reveal hidden stock.

DROP FUNCTION IF EXISTS network_search_offers(text, text, text, integer, integer);
CREATE OR REPLACE FUNCTION network_search_offers(
  p_query text DEFAULT NULL, p_category text DEFAULT NULL, p_sort text DEFAULT 'relevance', p_limit integer DEFAULT 30, p_offset integer DEFAULT 0,
  p_brand_id uuid DEFAULT NULL, p_supplier uuid DEFAULT NULL, p_in_stock_only boolean DEFAULT false, p_orderable_only boolean DEFAULT false,
  p_network_product_id uuid DEFAULT NULL, p_network_category_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_q text := lower(btrim(coalesce(p_query, ''))); v_g text := _net_gtin14(btrim(coalesce(p_query, '')));
        v_lim integer := least(greatest(coalesce(p_limit, 30), 1), 100); v_res jsonb;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  WITH base AS (
    SELECT o.id AS offer_id, o.tenant_id AS supplier_tenant, t.business_name AS supplier_name, p.name AS product_name, p.image_url,
           c.name AS category, u.name AS unit_name, u.code AS unit_code, o.price_mode, o.network_price, bp.price AS buyer_price,
           o.min_order_qty, o.show_stock, o.accept_new_buyers, o.delivery_areas, o.delivery_days, o.delivery_fee, o.notes,
           p.track_inventory, coalesce(p.reorder_level, 0) AS reorder_level, _net_available(o.tenant_id, p.id) AS avail,
           (SELECT max(i.last_movement_at) FROM lb_inventory i WHERE i.tenant_id = o.tenant_id AND i.product_id = p.id) AS stock_as_of,
           _net_connected(v_me, o.tenant_id) AS connected,
           np.id AS network_product_id, np.network_code, nb.name AS brand, nb.id AS brand_id, np.name AS catalogue_name, np.variant,
           np.net_content_qty, np.net_content_unit, np.pack_type, np.units_per_pack, nu.dimension AS base_dimension,
           np.net_content_qty * nu.to_base_factor * np.units_per_pack AS base_per_pack
    FROM network_offers o
    JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
    JOIN lb_products p ON p.id = o.product_id AND p.tenant_id = o.tenant_id AND p.is_active::text = 'active'
    LEFT JOIN lb_product_categories c ON c.id = p.category_id
    LEFT JOIN lb_product_units u ON u.id = p.unit_id
    LEFT JOIN network_products np ON np.id = o.network_product_id AND np.status IN ('PENDING_REVIEW','ACTIVE')
    LEFT JOIN network_brands nb ON nb.id = np.brand_id
    LEFT JOIN network_units nu ON nu.code = np.net_content_unit
    LEFT JOIN network_offer_buyer_prices bp ON bp.offer_id = o.id AND bp.buyer_tenant = v_me AND _net_connected(v_me, o.tenant_id)
    WHERE o.status = 'ACTIVE' AND o.tenant_id <> v_me
      AND (v_q = '' OR position(v_q IN lower(p.name)) > 0 OR position(v_q IN lower(t.business_name)) > 0
           OR position(v_q IN lower(coalesce(c.name, ''))) > 0 OR position(v_q IN lower(coalesce(nb.name, ''))) > 0
           OR position(v_q IN lower(coalesce(np.name, ''))) > 0 OR lower(coalesce(np.network_code, '')) = v_q
           OR (p.barcode IS NOT NULL AND lower(p.barcode) = v_q) OR _net_product_has_barcode(p.id, v_q)
           OR (v_g IS NOT NULL AND EXISTS (SELECT 1 FROM network_product_barcodes bc WHERE bc.network_product_id = o.network_product_id
                                           AND bc.status = 'ACTIVE' AND bc.barcode_normalised = v_g)))
      AND (p_category IS NULL OR p_category = '' OR c.name = p_category)
      AND (p_brand_id IS NULL OR np.brand_id = p_brand_id)
      AND (p_supplier IS NULL OR o.tenant_id = p_supplier)
      AND (p_network_product_id IS NULL OR o.network_product_id = p_network_product_id)
      AND (p_network_category_id IS NULL OR np.category_id = p_network_category_id
           OR np.category_id IN (SELECT id FROM network_categories WHERE parent_id = p_network_category_id))
      AND (NOT coalesce(p_in_stock_only, false) OR NOT (o.show_stock AND p.track_inventory AND _net_available(o.tenant_id, p.id) <= 0))
      AND (NOT coalesce(p_orderable_only, false) OR o.accept_new_buyers OR _net_connected(v_me, o.tenant_id))
  ), shaped AS (
    SELECT b.*, CASE WHEN b.price_mode = 'SHOW' THEN coalesce(b.buyer_price, b.network_price) ELSE b.buyer_price END AS price_now
    FROM base b
  ), ranked AS (
    SELECT s.*, row_number() OVER (ORDER BY
        CASE WHEN p_sort = 'price'      THEN s.price_now END ASC NULLS LAST,
        CASE WHEN p_sort = 'unit_price' THEN s.price_now / nullif(s.base_per_pack, 0) END ASC NULLS LAST,
        CASE WHEN p_sort = 'delivery'   THEN s.delivery_days END ASC NULLS LAST,
        CASE WHEN p_sort = 'moq'        THEN s.min_order_qty END ASC,
        s.product_name, s.supplier_name, s.offer_id) AS rn
    FROM shaped s
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'offer_id', r.offer_id, 'supplier_tenant', r.supplier_tenant, 'supplier_name', r.supplier_name, 'product_name', r.product_name,
      'image_url', r.image_url, 'category', r.category, 'unit', coalesce(r.unit_name, r.unit_code),
      'price_mode', r.price_mode, 'price', r.price_now, 'price_is_special', r.buyer_price IS NOT NULL,
      'min_order_qty', r.min_order_qty, 'delivery_days', r.delivery_days, 'delivery_fee', r.delivery_fee, 'delivery_areas', r.delivery_areas,
      'est_total_at_min', CASE WHEN r.price_now IS NULL THEN NULL ELSE r.price_now * r.min_order_qty + r.delivery_fee END,
      'stock', CASE WHEN NOT r.show_stock THEN NULL WHEN NOT r.track_inventory THEN 'AVAILABLE'
                    WHEN r.avail <= 0 THEN 'OUT' WHEN r.avail <= r.reorder_level THEN 'LOW' ELSE 'IN_STOCK' END,
      'stock_as_of', CASE WHEN r.show_stock THEN r.stock_as_of END,
      'can_order', r.accept_new_buyers OR r.connected, 'connected', r.connected, 'notes', r.notes,
      -- shared catalogue fields (null for offers not yet linked)
      'network_product_id', r.network_product_id, 'network_code', r.network_code, 'brand', r.brand, 'brand_id', r.brand_id,
      'catalogue_name', r.catalogue_name, 'variant', r.variant, 'net_content_qty', r.net_content_qty, 'net_content_unit', r.net_content_unit,
      'pack_type', r.pack_type, 'units_per_pack', r.units_per_pack, 'base_dimension', r.base_dimension,
      'price_per_base', CASE WHEN r.price_now IS NULL OR r.base_per_pack IS NULL THEN NULL ELSE round(r.price_now / r.base_per_pack, 6) END
    ) ORDER BY r.rn), '[]'::jsonb)
  INTO v_res FROM ranked r WHERE r.rn > greatest(coalesce(p_offset, 0), 0) AND r.rn <= greatest(coalesce(p_offset, 0), 0) + v_lim;
  RETURN v_res;
END $$;

-- filter lists for Find Stock (counts of live offers; same visibility rules as search)
CREATE OR REPLACE FUNCTION network_offer_brands() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'count', x.n) ORDER BY x.name) FROM (
    SELECT b.id, b.name, count(*) AS n FROM network_offers o
    JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
    JOIN lb_products p ON p.id = o.product_id AND p.is_active::text = 'active'
    JOIN network_products np ON np.id = o.network_product_id AND np.status IN ('PENDING_REVIEW','ACTIVE')
    JOIN network_brands b ON b.id = np.brand_id
    WHERE o.status = 'ACTIVE' AND o.tenant_id <> v_me GROUP BY b.id, b.name) x), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION network_offer_suppliers() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('tenant', x.tid, 'name', x.name, 'count', x.n) ORDER BY x.name) FROM (
    SELECT t.id AS tid, t.business_name AS name, count(*) AS n FROM network_offers o
    JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
    JOIN lb_products p ON p.id = o.product_id AND p.is_active::text = 'active'
    WHERE o.status = 'ACTIVE' AND o.tenant_id <> v_me GROUP BY t.id, t.business_name) x), '[]'::jsonb);
END $$;

-- ============================================================ who may call what ============================================================
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY[
    '_net_catalogue_requires_approval()', '_net_norm(text)', '_net_gtin14(text)', '_net_barcode_clean(text)',
    '_net_identity_key(uuid,text,text,numeric,text,text,numeric)', '_net_product_has_barcode(uuid,text)', '_net_product_barcodes(uuid)',
    '_net_product_json(uuid)', '_net_catalogue_approve(uuid,text)', '_net_catalogue_reject(uuid,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY[
    'network_catalogue_lookups()', 'network_search_products(text,uuid,uuid,integer,integer)', 'network_get_product(uuid)', 'network_match_barcode(text)',
    'network_propose_product(text,text,text,text,numeric,text,text,numeric,uuid,text,text,text)', 'network_request_product_change(uuid,jsonb,text)',
    'network_link_offer_product(uuid,uuid)', 'network_unlinked_offers()',
    'network_publish_offer(uuid,text,numeric,numeric,boolean,boolean,text[],integer,numeric,text,uuid)', 'network_my_offers()',
    'network_search_offers(text,text,text,integer,integer,uuid,uuid,boolean,boolean,uuid,uuid)', 'network_offer_brands()', 'network_offer_suppliers()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
