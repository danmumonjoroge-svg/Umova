-- 0001_market_schema.sql   (Umova Market: the link to the POS ERP engine, part 1 of 5: tables and internal helpers)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read integration/sql/README.md first.
--
-- HOW UMOVA MARKET LINKS TO THE ENGINE
--   * The buyer site never reads an ERP table. It calls allow-listed functions (files 0002 to 0004). Every table here is LOCKED:
--     RLS on, no policies, REVOKE ALL from PUBLIC, anon and authenticated.
--   * A seller opts in. Nothing in lb_products becomes public until the seller saves a public profile AND publishes the product (market_listings).
--   * The ERP stays the source of truth: price = lb_products.selling_price read live; availability = lb_inventory minus what the market has reserved.
--     Nothing here copies cost, SKU or stock quantities to a public place.
--   * Shoppers are ordinary Supabase auth users (auth.uid()). Sellers use their normal business session (get_current_tenant_id(), pos_require()).
--   * It needs only the base engine: pos_tenants, lb_products (id, tenant_id, name, selling_price, track_inventory, is_active), lb_inventory
--     (tenant_id, product_id, quantity), get_current_tenant_id(), pos_require(). It does NOT need the B2B network phases (36 to 62); if those are
--     present, their reservations are counted too so one stock item is not promised twice.
--
-- WHAT THIS FILE DOES NOT DO
--   * No payment handling of any kind (spec section 17): orders are placed, paid outside the platform.
--   * Nothing posts a sale, invoice or stock movement in the seller's ERP. Reservations hold the stock; posting is the later integration step.
--   * No road routing: distances are straight-line and labelled so.
-- ROLLBACK: DROP TABLE market_* CASCADE (all tables of this file); DROP FUNCTION _mkt_* ; the engine tables are untouched.

DO $$ BEGIN
  IF to_regclass('public.pos_tenants') IS NULL OR to_regclass('public.lb_products') IS NULL OR to_regclass('public.lb_inventory') IS NULL
     OR to_regprocedure('get_current_tenant_id()') IS NULL OR to_regprocedure('pos_require(text[])') IS NULL THEN
    RAISE EXCEPTION 'Umova Market needs the base POS engine (pos_tenants, lb_products, lb_inventory, get_current_tenant_id, pos_require). Apply it first.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS market_categories (
  slug text PRIMARY KEY CHECK (slug ~ '^[a-z0-9-]{2,30}$'),
  name text NOT NULL, sort integer NOT NULL DEFAULT 100
);
CREATE TABLE IF NOT EXISTS market_places (            -- towns, estates and landmarks for the manual location picker (a small first draft, see README)
  id serial PRIMARY KEY, name text NOT NULL, county text, kind text NOT NULL DEFAULT 'TOWN' CHECK (kind IN ('TOWN','ESTATE','LANDMARK')),
  latitude numeric(9,6) NOT NULL, longitude numeric(9,6) NOT NULL, UNIQUE (name, county)
);

CREATE TABLE IF NOT EXISTS market_seller_profiles (
  public_id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),       -- the only seller id the public ever sees (never the tenant id)
  tenant_id          uuid NOT NULL UNIQUE,
  display_name       text NOT NULL CHECK (length(btrim(display_name)) BETWEEN 2 AND 80),
  description        text CHECK (description IS NULL OR length(description) <= 600),
  logo_url           text CHECK (logo_url IS NULL OR (logo_url ~ '^https://' AND length(logo_url) <= 500)),
  business_type      text NOT NULL DEFAULT 'Shop' CHECK (length(btrim(business_type)) BETWEEN 2 AND 40),
  county             text CHECK (county IS NULL OR length(county) <= 60),
  town               text CHECK (town IS NULL OR length(town) <= 60),
  estate             text CHECK (estate IS NULL OR length(estate) <= 80),
  latitude           numeric(9,6) CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90),      -- PRIVATE: used for distance only
  longitude          numeric(9,6) CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
  share_pin          boolean NOT NULL DEFAULT false,                   -- may the pin be drawn on the public map (rounded to about 110 m)
  opening_hours      jsonb NOT NULL DEFAULT '{}',
  phone              text CHECK (phone IS NULL OR phone ~ '^\+?[0-9 ]{7,16}$'),
  show_phone         boolean NOT NULL DEFAULT false,
  collection_enabled boolean NOT NULL DEFAULT true,
  collection_note    text CHECK (collection_note IS NULL OR length(collection_note) <= 200),   -- shown to a buyer only on their own accepted order
  delivery_enabled   boolean NOT NULL DEFAULT false,
  delivery_fee       numeric CHECK (delivery_fee IS NULL OR delivery_fee >= 0),                -- the seller's own flat fee; NULL means "agreed with the buyer"
  delivery_note      text CHECK (delivery_note IS NULL OR length(delivery_note) <= 200),
  is_public          boolean NOT NULL DEFAULT false,
  status             text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','SUSPENDED')),
  created_at         timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((latitude IS NULL) = (longitude IS NULL))
);

CREATE TABLE IF NOT EXISTS market_listings (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id        uuid NOT NULL,
  product_id       uuid NOT NULL REFERENCES lb_products(id),
  title            text NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 120),
  brand            text CHECK (brand IS NULL OR length(brand) <= 60),
  pack_size        text CHECK (pack_size IS NULL OR length(pack_size) <= 40),
  unit_label       text CHECK (unit_label IS NULL OR length(unit_label) <= 20),
  description      text CHECK (description IS NULL OR length(description) <= 600),
  image_url        text CHECK (image_url IS NULL OR (image_url ~ '^https://' AND length(image_url) <= 500)),
  category         text NOT NULL REFERENCES market_categories(slug),
  product_key      text NOT NULL CHECK (length(product_key) BETWEEN 2 AND 160),   -- what makes two listings comparable: same key = same product and pack
  min_qty          numeric NOT NULL DEFAULT 1 CHECK (min_qty > 0),
  is_published     boolean NOT NULL DEFAULT true,                                 -- the seller's own pause switch
  last_price       numeric, price_updated_at timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (product_id)
);
CREATE INDEX IF NOT EXISTS market_listings_key_idx ON market_listings (product_key) WHERE is_published;
CREATE INDEX IF NOT EXISTS market_listings_tenant_idx ON market_listings (tenant_id);

CREATE TABLE IF NOT EXISTS market_listing_tiers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), listing_id uuid NOT NULL REFERENCES market_listings(id) ON DELETE CASCADE,
  min_qty numeric NOT NULL CHECK (min_qty > 0), unit_price numeric NOT NULL CHECK (unit_price >= 0),
  kind text NOT NULL DEFAULT 'BULK' CHECK (kind IN ('BULK','WHOLESALE')), UNIQUE (listing_id, min_qty)
);
CREATE TABLE IF NOT EXISTS market_price_history (
  id bigserial PRIMARY KEY, listing_id uuid NOT NULL REFERENCES market_listings(id) ON DELETE CASCADE, price numeric NOT NULL, seen_at timestamptz NOT NULL DEFAULT now()
);

CREATE SEQUENCE IF NOT EXISTS market_order_seq;
CREATE TABLE IF NOT EXISTS market_checkouts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), checkout_ref text NOT NULL UNIQUE, buyer_id uuid NOT NULL,
  client_reference text NOT NULL CHECK (length(client_reference) BETWEEN 8 AND 80), request_hash text NOT NULL, result jsonb,
  buyer_name text NOT NULL, buyer_phone text NOT NULL, note text, goods_total numeric NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (buyer_id, client_reference)
);
-- vetted independent transporters (a staff member approves each one before shoppers can choose it)
CREATE TABLE IF NOT EXISTS market_transporters (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), public_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(), user_id uuid NOT NULL UNIQUE,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 80), phone text NOT NULL,
  vehicle_type text NOT NULL CHECK (vehicle_type IN ('BODA','TUKTUK','CAR','PICKUP','VAN','LORRY')), vehicle_reg text NOT NULL CHECK (length(btrim(vehicle_reg)) BETWEEN 4 AND 12),
  load_kg integer CHECK (load_kg IS NULL OR load_kg BETWEEN 1 AND 40000), base_town text, areas text[] NOT NULL DEFAULT '{}', latitude numeric, longitude numeric,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','APPROVED','REJECTED','SUSPENDED')), vetted_at timestamptz, vetted_note text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS market_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), checkout_id uuid NOT NULL REFERENCES market_checkouts(id), order_ref text NOT NULL UNIQUE,
  buyer_id uuid NOT NULL, seller_tenant uuid NOT NULL, seller_public_id uuid NOT NULL, seller_name text NOT NULL,
  status text NOT NULL DEFAULT 'PLACED' CHECK (status IN ('PLACED','ACCEPTED','REJECTED','PREPARING','READY','DISPATCHED','COLLECTED','COMPLETED','CANCELLED')),
  fulfilment text NOT NULL CHECK (fulfilment IN ('COLLECTION','SELLER_DELIVERY','TRANSPORTER')),
  delivery_address text, delivery_fee numeric CHECK (delivery_fee IS NULL OR delivery_fee >= 0), fee_known boolean NOT NULL DEFAULT false,
  goods_total numeric NOT NULL, buyer_name text NOT NULL, buyer_phone text NOT NULL, buyer_note text, seller_note text, cancel_reason text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), completed_at timestamptz,
  transporter_id uuid REFERENCES market_transporters(id), transporter_name text, transporter_phone text, transporter_vehicle text, transporter_vehicle_reg text   -- a copy taken when the shopper chose, so later edits do not rewrite history
);
CREATE INDEX IF NOT EXISTS market_orders_buyer_idx ON market_orders (buyer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS market_orders_seller_idx ON market_orders (seller_tenant, created_at DESC);
CREATE TABLE IF NOT EXISTS market_order_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL REFERENCES market_orders(id), listing_id uuid NOT NULL REFERENCES market_listings(id),
  product_id uuid NOT NULL,                                  -- seller-private, never returned to the buyer
  title text NOT NULL, unit_label text, category text, product_key text,
  qty numeric NOT NULL CHECK (qty > 0), original_price numeric NOT NULL, unit_price numeric NOT NULL, line_total numeric NOT NULL,
  alt_avg_price numeric                                       -- average price of comparable listings at the time (for the honest savings estimate), NULL if none
);
CREATE INDEX IF NOT EXISTS market_order_lines_order_idx ON market_order_lines (order_id);
CREATE TABLE IF NOT EXISTS market_order_events (
  id bigserial PRIMARY KEY, order_id uuid NOT NULL REFERENCES market_orders(id), actor text NOT NULL CHECK (actor IN ('BUYER','SELLER','SYSTEM')),
  event text NOT NULL, detail jsonb, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS market_reservations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_line_id uuid NOT NULL REFERENCES market_order_lines(id), tenant_id uuid NOT NULL, product_id uuid NOT NULL,
  qty numeric NOT NULL CHECK (qty > 0), status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','CONSUMED','RELEASED')),
  erp_posted boolean NOT NULL DEFAULT false,                  -- set by the later ERP integration once the sale has reduced lb_inventory
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS market_reservations_open_idx ON market_reservations (tenant_id, product_id) WHERE status = 'ACTIVE' OR (status = 'CONSUMED' AND NOT erp_posted);

CREATE TABLE IF NOT EXISTS market_reviews (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL UNIQUE REFERENCES market_orders(id), buyer_id uuid NOT NULL, seller_tenant uuid NOT NULL, seller_public_id uuid NOT NULL,
  r_overall smallint NOT NULL CHECK (r_overall BETWEEN 1 AND 5), r_quality smallint CHECK (r_quality BETWEEN 1 AND 5), r_description smallint CHECK (r_description BETWEEN 1 AND 5),
  r_price smallint CHECK (r_price BETWEEN 1 AND 5), r_communication smallint CHECK (r_communication BETWEEN 1 AND 5), r_preparation smallint CHECK (r_preparation BETWEEN 1 AND 5),
  r_fulfilment smallint CHECK (r_fulfilment BETWEEN 1 AND 5),
  comment text CHECK (comment IS NULL OR length(comment) <= 500), reply text CHECK (reply IS NULL OR length(reply) <= 500), replied_at timestamptz,
  status text NOT NULL DEFAULT 'VISIBLE' CHECK (status IN ('VISIBLE','HIDDEN')), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS market_reviews_seller_idx ON market_reviews (seller_public_id, created_at DESC) WHERE status = 'VISIBLE';
CREATE TABLE IF NOT EXISTS market_product_ratings (
  review_id uuid NOT NULL REFERENCES market_reviews(id) ON DELETE CASCADE, listing_id uuid NOT NULL REFERENCES market_listings(id), rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
  PRIMARY KEY (review_id, listing_id)
);
CREATE TABLE IF NOT EXISTS market_price_reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), buyer_id uuid NOT NULL, order_id uuid NOT NULL REFERENCES market_orders(id), listing_id uuid NOT NULL REFERENCES market_listings(id),
  seller_tenant uuid NOT NULL, advertised numeric, charged numeric, note text NOT NULL CHECK (length(btrim(note)) BETWEEN 3 AND 500),
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','UPHELD','DISMISSED')), created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (order_id, listing_id)
);
CREATE TABLE IF NOT EXISTS market_views (buyer_id uuid NOT NULL, seller_public_id uuid NOT NULL, viewed_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS market_views_buyer_idx ON market_views (buyer_id, viewed_at DESC);

-- history is append-only
CREATE OR REPLACE FUNCTION _mkt_history_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'This history cannot be changed.' USING ERRCODE = '42501'; END $$;
DROP TRIGGER IF EXISTS market_order_events_immutable ON market_order_events;
CREATE TRIGGER market_order_events_immutable BEFORE UPDATE OR DELETE ON market_order_events FOR EACH ROW EXECUTE FUNCTION _mkt_history_guard();
-- a confirmed order line never changes its price (spec 7.3, rule 5)
CREATE OR REPLACE FUNCTION _mkt_line_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.unit_price IS DISTINCT FROM OLD.unit_price OR NEW.qty IS DISTINCT FROM OLD.qty OR NEW.line_total IS DISTINCT FROM OLD.line_total OR NEW.original_price IS DISTINCT FROM OLD.original_price THEN
    RAISE EXCEPTION 'The agreed price and quantity of an order line cannot be changed.' USING ERRCODE = '42501'; END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS market_order_lines_price_lock ON market_order_lines;
CREATE TRIGGER market_order_lines_price_lock BEFORE UPDATE ON market_order_lines FOR EACH ROW EXECUTE FUNCTION _mkt_line_guard();

CREATE TABLE IF NOT EXISTS market_transporter_ratings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL UNIQUE REFERENCES market_orders(id), buyer_id uuid NOT NULL, transporter_id uuid NOT NULL REFERENCES market_transporters(id),
  rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5), comment text CHECK (comment IS NULL OR length(comment) <= 500), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS market_delivery_reports (   -- lost / damaged / late goods: the transporter is responsible once the goods are handed over
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL REFERENCES market_orders(id), buyer_id uuid NOT NULL, transporter_id uuid NOT NULL REFERENCES market_transporters(id),
  kind text NOT NULL CHECK (kind IN ('LOST','DAMAGED','LATE')), note text NOT NULL CHECK (length(note) BETWEEN 3 AND 500), created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (order_id, kind)
);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['market_transporters','market_transporter_ratings','market_delivery_reports','market_categories','market_places','market_seller_profiles','market_listings','market_listing_tiers','market_price_history','market_checkouts','market_orders',
                           'market_order_lines','market_order_events','market_reservations','market_reviews','market_product_ratings','market_price_reports','market_views'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;
REVOKE ALL ON SEQUENCE market_order_seq, market_price_history_id_seq, market_order_events_id_seq, market_places_id_seq FROM PUBLIC, anon, authenticated;

-- ============================================================ internal helpers (nobody can call these from the API) ============================================================

-- the signed-in shopper (any ordinary sign-in)
CREATE OR REPLACE FUNCTION _mkt_buyer() RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v uuid := auth.uid();
BEGIN IF v IS NULL THEN RAISE EXCEPTION 'Sign in to continue.' USING ERRCODE = '42501'; END IF; RETURN v; END $$;

-- the seller's own business (a business session)
CREATE OR REPLACE FUNCTION _mkt_seller() RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v uuid := get_current_tenant_id();
BEGIN IF v IS NULL THEN RAISE EXCEPTION 'No business in this session.' USING ERRCODE = '42501'; END IF; RETURN v; END $$;

-- the day in Kenya
CREATE OR REPLACE FUNCTION _mkt_today() RETURNS date LANGUAGE sql STABLE AS $$ SELECT (now() AT TIME ZONE 'Africa/Nairobi')::date $$;

-- straight-line distance in km (haversine); NULL if either point is missing. NOT road distance.
CREATE OR REPLACE FUNCTION _mkt_km(a_lat numeric, a_lng numeric, b_lat numeric, b_lng numeric) RETURNS numeric LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN a_lat IS NULL OR a_lng IS NULL OR b_lat IS NULL OR b_lng IS NULL THEN NULL ELSE
    round((2 * 6371 * asin(least(1, sqrt(power(sin(radians((b_lat - a_lat)::float8) / 2), 2) + cos(radians(a_lat::float8)) * cos(radians(b_lat::float8)) * power(sin(radians((b_lng - a_lng)::float8) / 2), 2)))))::numeric * 2) / 2 END
$$;   -- rounded to the nearest 0.5 km so repeated searches cannot pin a shop down

-- stock held for shoppers or for the B2B network (so one item is never promised twice)
CREATE OR REPLACE FUNCTION _mkt_reserved(p_tenant uuid, p_product uuid) RETURNS numeric LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v numeric; n numeric := 0;
BEGIN
  SELECT coalesce(sum(qty), 0) INTO v FROM market_reservations WHERE tenant_id = p_tenant AND product_id = p_product AND (status = 'ACTIVE' OR (status = 'CONSUMED' AND NOT erp_posted));
  IF to_regclass('public.network_reservations') IS NOT NULL THEN
    EXECUTE 'SELECT coalesce(sum(quantity), 0) FROM network_reservations WHERE supplier_tenant = $1 AND product_id = $2 AND status = ''ACTIVE''' INTO n USING p_tenant, p_product;
  END IF;
  RETURN v + n;
END $$;

-- how many can be sold right now (NULL = not tracked: always available). Never returned to the public as a number.
CREATE OR REPLACE FUNCTION _mkt_available(p_tenant uuid, p_product uuid) RETURNS numeric LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_track boolean; v_on numeric;
BEGIN
  SELECT coalesce(track_inventory, true) INTO v_track FROM lb_products WHERE id = p_product AND tenant_id = p_tenant;
  IF NOT FOUND THEN RETURN 0; END IF;
  IF NOT v_track THEN RETURN NULL; END IF;
  SELECT coalesce(sum(quantity), 0) INTO v_on FROM lb_inventory WHERE tenant_id = p_tenant AND product_id = p_product;
  RETURN greatest(v_on - _mkt_reserved(p_tenant, p_product), 0);
END $$;

-- today's unit price for a quantity: the engine's retail price, or the best bulk / wholesale tier the quantity reaches, whichever is lower. NULL if no valid price.
CREATE OR REPLACE FUNCTION _mkt_unit_price(p_listing uuid, p_qty numeric) RETURNS numeric LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_retail numeric; v_tier numeric;
BEGIN
  SELECT p.selling_price INTO v_retail FROM market_listings l JOIN lb_products p ON p.id = l.product_id AND p.tenant_id = l.tenant_id WHERE l.id = p_listing;
  IF v_retail IS NULL OR v_retail <= 0 THEN RETURN NULL; END IF;
  SELECT min(unit_price) INTO v_tier FROM market_listing_tiers WHERE listing_id = p_listing AND min_qty <= p_qty;
  RETURN least(v_retail, coalesce(v_tier, v_retail));
END $$;

-- is this listing on show right now? published, seller public and active, product active, priced, in stock
CREATE OR REPLACE FUNCTION _mkt_visible(p_listing uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE l market_listings; s market_seller_profiles; a numeric;
BEGIN
  SELECT * INTO l FROM market_listings WHERE id = p_listing AND is_published;
  IF NOT FOUND THEN RETURN false; END IF;
  SELECT * INTO s FROM market_seller_profiles WHERE tenant_id = l.tenant_id AND is_public AND status = 'ACTIVE';
  IF NOT FOUND THEN RETURN false; END IF;
  IF NOT EXISTS (SELECT 1 FROM lb_products WHERE id = l.product_id AND tenant_id = l.tenant_id AND is_active::text = 'active') THEN RETURN false; END IF;
  IF _mkt_unit_price(l.id, l.min_qty) IS NULL THEN RETURN false; END IF;
  a := _mkt_available(l.tenant_id, l.product_id);
  RETURN a IS NULL OR a > 0;
END $$;

-- the public seller rating (average of overall ratings of visible reviews)
CREATE OR REPLACE FUNCTION _mkt_rating(p_seller_public uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object('avg', CASE WHEN count(*) = 0 THEN NULL ELSE round(avg(r_overall), 1) END, 'count', count(*))
  FROM market_reviews WHERE seller_public_id = p_seller_public AND status = 'VISIBLE'
$$;

CREATE OR REPLACE FUNCTION _mkt_event(p_order uuid, p_actor text, p_event text, p_detail jsonb DEFAULT NULL) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  INSERT INTO market_order_events (order_id, actor, event, detail) VALUES (p_order, p_actor, p_event, p_detail)
$$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['_mkt_history_guard()','_mkt_line_guard()','_mkt_buyer()','_mkt_seller()','_mkt_today()','_mkt_km(numeric,numeric,numeric,numeric)','_mkt_reserved(uuid,uuid)','_mkt_available(uuid,uuid)',
    '_mkt_unit_price(uuid,numeric)','_mkt_visible(uuid)','_mkt_rating(uuid)','_mkt_event(uuid,text,text,jsonb)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
