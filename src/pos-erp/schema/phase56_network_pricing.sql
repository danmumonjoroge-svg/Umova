-- phase56_network_pricing.sql   (My Business Network, Phase 3: price breaks, one pricing rule, compare by quantity, price history)
-- STATUS: written and tested on a SCRATCH database only (schema/tests/phase56_run.sh). NOT applied to any real database.
--
-- RUN ORDER: phase35 -> phase36 -> phase55 -> THIS FILE. Safe to run twice. After this file, never re-run phase36_network.sql
-- or phase55_network_catalogue.sql (they recreate the older function signatures); re-run this file instead.
--
-- WHAT IT DOES
--   * ONE pricing rule: _net_price_for(offer, buyer, quantity, date). Find Stock, Compare and network_submit_order all call it,
--     so the same quantity gives the same price and total everywhere. There is no second copy of the rule.
--   * Whole-quantity price breaks: the tier price applies to EVERY unit on the line (blueprint FR-QD-1..5, owner decision D8 default).
--     Tier = the largest min_qty not above the quantity and valid on the date. Below the first tier the normal network price applies.
--   * A buyer with a contract price pays the LOWER of the contract price and the public (tier) price, never more than the public one.
--     NOTE: this is a behaviour change from phase36, where a contract price always replaced the public price even when it was higher.
--   * Minimum order, order multiples and offer validity dates are enforced at quote time and at submit time.
--   * Price history: append-only, fed by triggers (normal price, price breaks, contract prices). Contract prices are shown only to
--     the buyer they belong to and to the seller who set them. A market range is returned only when >= 3 sellers contribute.
--   * network_compare_offers: 2 to 4 offers at one quantity, per-row best marks, no overall winner.
--
-- NEW OBJECTS
--   tables (locked like every network table: RLS on, no policies, no grants): network_offer_price_breaks, network_offer_price_history
--   columns on network_offers: order_multiple, valid_from, valid_until, delivery_terms, units_per_sell_unit
--   type network_price_quote (result of the pricing function)
--   API functions (authenticated only, never anon): network_set_offer_price_breaks, network_set_offer_terms, network_compare_offers,
--     network_price_history, network_quote_offer
--   REPLACED (old signatures dropped, new ones only ADD optional trailing parameters / output fields):
--     network_publish_offer (+ p_price_breaks), network_search_offers (+ p_quantity), network_my_offers (+ new fields),
--     network_submit_order (same signature, prices through _net_price_for)
--   internal helpers (revoked from everyone): _net_today, _net_price_for, _net_validate_tiers, _net_write_tiers, _net_tiers_json,
--     _net_stock_band, and the history trigger functions.
--
-- ERROR CODES (unchanged): 42501 not allowed / not found, 22023 bad input, P0410 price changed, P0411 offer no longer orderable
--   (ended, not started, paused, removed), P0412 not enough stock.
--
-- ROLLBACK: DROP the 4 new API functions; DROP TABLE network_offer_price_history, network_offer_price_breaks; DROP TYPE network_price_quote;
--   ALTER TABLE network_offers DROP COLUMN ... (5 columns). Then re-run phase55 and phase36's network_submit_order to restore the old functions.

DO $$ BEGIN
  IF to_regprocedure('network_search_offers(text,text,text,integer,integer,uuid,uuid,boolean,boolean,uuid,uuid)') IS NULL
     AND to_regprocedure('network_search_offers(text,text,text,integer,integer,uuid,uuid,boolean,boolean,uuid,uuid,numeric)') IS NULL THEN
    RAISE EXCEPTION 'phase56 needs phase55_network_catalogue.sql first (network_search_offers not found).';
  END IF;
END $$;

-- ============================================================ tables and columns ============================================================

ALTER TABLE network_offers ADD COLUMN IF NOT EXISTS order_multiple      numeric CHECK (order_multiple IS NULL OR order_multiple > 0);
ALTER TABLE network_offers ADD COLUMN IF NOT EXISTS valid_from          date;
ALTER TABLE network_offers ADD COLUMN IF NOT EXISTS valid_until         date;
ALTER TABLE network_offers ADD COLUMN IF NOT EXISTS delivery_terms      text CHECK (delivery_terms IS NULL OR length(delivery_terms) <= 500);
ALTER TABLE network_offers ADD COLUMN IF NOT EXISTS units_per_sell_unit numeric NOT NULL DEFAULT 1 CHECK (units_per_sell_unit > 0);   -- shared packs in one unit the offer is sold by
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'network_offers_validity_chk') THEN
    ALTER TABLE network_offers ADD CONSTRAINT network_offers_validity_chk CHECK (valid_from IS NULL OR valid_until IS NULL OR valid_from <= valid_until);
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS network_offer_price_breaks (       -- whole-quantity tiers: the tier price applies to every unit on the line
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_id    uuid NOT NULL REFERENCES network_offers(id) ON DELETE CASCADE,
  min_qty     numeric NOT NULL CHECK (min_qty > 0),
  unit_price  numeric NOT NULL CHECK (unit_price > 0),
  valid_from  date,
  valid_until date,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (offer_id, min_qty),                                 -- one tier per quantity, so validity windows can never overlap for the same min_qty
  CHECK (valid_from IS NULL OR valid_until IS NULL OR valid_from <= valid_until)
);
CREATE INDEX IF NOT EXISTS network_offer_price_breaks_offer_idx ON network_offer_price_breaks (offer_id, min_qty);

CREATE TABLE IF NOT EXISTS network_offer_price_history (      -- append-only; no foreign key on purpose, so history survives anything done to an offer
  id                          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  offer_id                    uuid NOT NULL,
  seller_tenant               uuid NOT NULL,
  original_network_product_id uuid,                           -- the shared product the offer was linked to WHEN this row was written (survives later merges)
  kind                        text NOT NULL CHECK (kind IN ('BASE','TIER','TIERS_CLEARED','CONTRACT')),
  min_qty                     numeric,                        -- TIER only
  unit_price                  numeric,                        -- NULL on BASE = price withdrawn (request-only); NULL on CONTRACT = contract price removed
  buyer_tenant                uuid,                           -- CONTRACT only
  changed_by                  uuid,
  changed_at                  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS network_offer_price_history_offer_idx   ON network_offer_price_history (offer_id, changed_at);
CREATE INDEX IF NOT EXISTS network_offer_price_history_product_idx ON network_offer_price_history (original_network_product_id, changed_at);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['network_offer_price_breaks','network_offer_price_history'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;

DO $$ BEGIN
  CREATE TYPE network_price_quote AS (
    unit_price     numeric,    -- what the buyer pays per unit at this quantity (NULL = the supplier will quote)
    line_total     numeric,    -- unit_price * quantity (NULL when there is no price)
    source         text,       -- CONTRACT | TIER | BASE | QUOTE
    tier_min_qty   numeric,    -- the public tier that applied, if any
    base_price     numeric,    -- the supplier's normal public price
    tier_price     numeric,    -- the public tier price at this quantity, if any
    contract_price numeric,    -- this buyer's own contract price, if any (never returned by an API function except as a flag)
    problem        text,       -- NULL | EXPIRED | NOT_STARTED | BELOW_MIN | NOT_MULTIPLE
    qty_needed     numeric     -- BELOW_MIN: the minimum order; NOT_MULTIPLE: the next valid quantity
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- ============================================================ internal helpers (not callable from the API) ============================================================

CREATE OR REPLACE FUNCTION _net_today() RETURNS date
LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$ SELECT (now() AT TIME ZONE 'Africa/Nairobi')::date $$;

CREATE OR REPLACE FUNCTION _net_stock_band(p_show boolean, p_track boolean, p_avail numeric, p_reorder numeric) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT CASE WHEN NOT p_show THEN NULL WHEN NOT p_track THEN 'AVAILABLE' WHEN p_avail <= 0 THEN 'OUT' WHEN p_avail <= p_reorder THEN 'LOW' ELSE 'IN_STOCK' END
$$;

-- THE pricing rule. Everything that shows or charges a price calls this. To change to marginal (step) tiers, change only this function
-- (and note that network_confirm_order multiplies the stored unit_price by the confirmed quantity, so it would need the same change).
CREATE OR REPLACE FUNCTION _net_price_for(p_offer uuid, p_buyer uuid, p_qty numeric, p_on date) RETURNS network_price_quote
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o network_offers; q network_price_quote; v_tmin numeric; v_tprice numeric; v_public numeric;
BEGIN
  SELECT * INTO o FROM network_offers WHERE id = p_offer;
  IF NOT FOUND OR p_qty IS NULL OR p_qty <= 0 THEN RETURN NULL; END IF;

  q.base_price := CASE WHEN o.price_mode = 'SHOW' THEN o.network_price END;
  IF q.base_price IS NOT NULL THEN
    SELECT b.min_qty, b.unit_price INTO v_tmin, v_tprice FROM network_offer_price_breaks b
     WHERE b.offer_id = o.id AND b.min_qty <= p_qty
       AND (b.valid_from IS NULL OR b.valid_from <= p_on) AND (b.valid_until IS NULL OR b.valid_until >= p_on)
     ORDER BY b.min_qty DESC LIMIT 1;
    IF FOUND THEN q.tier_min_qty := v_tmin; q.tier_price := v_tprice; END IF;
  END IF;
  v_public := coalesce(q.tier_price, q.base_price);

  IF _net_connected(p_buyer, o.tenant_id) THEN
    SELECT price INTO q.contract_price FROM network_offer_buyer_prices WHERE offer_id = o.id AND buyer_tenant = p_buyer;
  END IF;

  IF q.contract_price IS NOT NULL AND (v_public IS NULL OR q.contract_price <= v_public) THEN
    q.unit_price := q.contract_price; q.source := 'CONTRACT'; q.tier_min_qty := NULL;
  ELSIF v_public IS NOT NULL THEN
    q.unit_price := v_public; q.source := CASE WHEN q.tier_price IS NOT NULL THEN 'TIER' ELSE 'BASE' END;
  ELSE
    q.source := 'QUOTE';
  END IF;
  IF q.unit_price IS NOT NULL THEN q.line_total := q.unit_price * p_qty; END IF;

  IF o.valid_until IS NOT NULL AND o.valid_until < p_on THEN q.problem := 'EXPIRED';
  ELSIF o.valid_from IS NOT NULL AND o.valid_from > p_on THEN q.problem := 'NOT_STARTED';
  ELSIF p_qty < o.min_order_qty THEN q.problem := 'BELOW_MIN'; q.qty_needed := o.min_order_qty;
  ELSIF o.order_multiple IS NOT NULL AND mod(p_qty, o.order_multiple) <> 0 THEN
    q.problem := 'NOT_MULTIPLE'; q.qty_needed := ceil(p_qty / o.order_multiple) * o.order_multiple;
  END IF;
  RETURN q;
END $$;

-- Validates a tier list against the offer's own rules and returns it normalised and sorted. Raises 22023 with a sentence a person can read.
CREATE OR REPLACE FUNCTION _net_validate_tiers(p_tiers jsonb, p_moq numeric, p_base numeric, p_mode text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = public, pg_temp AS $$
DECLARE r record; v_prev_q numeric; v_prev_p numeric; v_out jsonb := '[]'::jsonb; v_n integer := 0;
BEGIN
  IF p_tiers IS NULL OR jsonb_typeof(p_tiers) <> 'array' THEN RAISE EXCEPTION 'Price breaks must be a list.' USING ERRCODE = '22023'; END IF;
  IF jsonb_array_length(p_tiers) = 0 THEN RETURN '[]'::jsonb; END IF;
  IF jsonb_array_length(p_tiers) > 10 THEN RAISE EXCEPTION 'You can have at most 10 price breaks.' USING ERRCODE = '22023'; END IF;
  IF p_mode IS DISTINCT FROM 'SHOW' OR p_base IS NULL THEN
    RAISE EXCEPTION 'Price breaks need a shown price. Choose "Show my price" first.' USING ERRCODE = '22023';
  END IF;
  BEGIN
    FOR r IN SELECT x.min_qty, x.unit_price, x.valid_from, x.valid_until
               FROM jsonb_to_recordset(p_tiers) AS x(min_qty numeric, unit_price numeric, valid_from date, valid_until date)
              ORDER BY x.min_qty LOOP
      v_n := v_n + 1;
      IF r.min_qty IS NULL OR r.min_qty <= 0 OR r.unit_price IS NULL OR r.unit_price <= 0 THEN
        RAISE EXCEPTION 'Every price break needs a quantity and a price above zero.' USING ERRCODE = '22023';
      END IF;
      IF r.valid_from IS NOT NULL AND r.valid_until IS NOT NULL AND r.valid_from > r.valid_until THEN
        RAISE EXCEPTION 'A price break cannot end before it starts.' USING ERRCODE = '22023';
      END IF;
      IF v_prev_q IS NOT NULL AND r.min_qty = v_prev_q THEN RAISE EXCEPTION 'Two price breaks cannot start at the same quantity.' USING ERRCODE = '22023'; END IF;
      IF v_prev_p IS NOT NULL AND r.unit_price > v_prev_p THEN RAISE EXCEPTION 'A bigger quantity cannot cost more per unit than a smaller one.' USING ERRCODE = '22023'; END IF;
      IF v_n = 1 AND r.min_qty < p_moq THEN RAISE EXCEPTION 'The first price break must start at or above your smallest order (%).', p_moq USING ERRCODE = '22023'; END IF;
      IF r.unit_price > p_base THEN RAISE EXCEPTION 'A price break cannot be higher than your normal price (%).', p_base USING ERRCODE = '22023'; END IF;
      v_prev_q := r.min_qty; v_prev_p := r.unit_price;
      v_out := v_out || jsonb_build_object('min_qty', r.min_qty, 'unit_price', r.unit_price, 'valid_from', r.valid_from, 'valid_until', r.valid_until);
    END LOOP;
  EXCEPTION WHEN invalid_text_representation OR invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range THEN
    RAISE EXCEPTION 'A price break has a quantity, price or date that is not valid.' USING ERRCODE = '22023';
  END;
  RETURN v_out;
END $$;

CREATE OR REPLACE FUNCTION _net_tiers_json(p_offer uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(jsonb_agg(jsonb_build_object('min_qty', b.min_qty, 'unit_price', b.unit_price, 'valid_from', b.valid_from, 'valid_until', b.valid_until) ORDER BY b.min_qty), '[]'::jsonb)
    FROM network_offer_price_breaks b WHERE b.offer_id = p_offer
$$;

-- Replaces the tier set of one offer. The caller has already validated p_tiers with _net_validate_tiers.
CREATE OR REPLACE FUNCTION _net_write_tiers(p_offer uuid, p_tiers jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM network_offer_price_breaks WHERE offer_id = p_offer) THEN
    DELETE FROM network_offer_price_breaks WHERE offer_id = p_offer;
    INSERT INTO network_offer_price_history (offer_id, seller_tenant, original_network_product_id, kind, changed_by)
      SELECT o.id, o.tenant_id, o.network_product_id, 'TIERS_CLEARED', _net_staff() FROM network_offers o WHERE o.id = p_offer;
  END IF;
  INSERT INTO network_offer_price_breaks (offer_id, min_qty, unit_price, valid_from, valid_until)
    SELECT p_offer, (e ->> 'min_qty')::numeric, (e ->> 'unit_price')::numeric, nullif(e ->> 'valid_from', '')::date, nullif(e ->> 'valid_until', '')::date
      FROM jsonb_array_elements(p_tiers) e;
END $$;

-- ============================================================ price history triggers ============================================================

CREATE OR REPLACE FUNCTION _net_hist_offer() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_new numeric := CASE WHEN NEW.price_mode = 'SHOW' THEN NEW.network_price END; v_old numeric;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_old := CASE WHEN OLD.price_mode = 'SHOW' THEN OLD.network_price END;
    IF v_old IS NOT DISTINCT FROM v_new THEN RETURN NULL; END IF;
  ELSIF v_new IS NULL THEN RETURN NULL;
  END IF;
  INSERT INTO network_offer_price_history (offer_id, seller_tenant, original_network_product_id, kind, unit_price, changed_by)
  VALUES (NEW.id, NEW.tenant_id, NEW.network_product_id, 'BASE', v_new, _net_staff());
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION _net_hist_break() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO network_offer_price_history (offer_id, seller_tenant, original_network_product_id, kind, min_qty, unit_price, changed_by)
  SELECT o.id, o.tenant_id, o.network_product_id, 'TIER', NEW.min_qty, NEW.unit_price, _net_staff() FROM network_offers o WHERE o.id = NEW.offer_id;
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION _net_hist_contract() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_off uuid := coalesce(NEW.offer_id, OLD.offer_id); v_buyer uuid := coalesce(NEW.buyer_tenant, OLD.buyer_tenant);
BEGIN
  INSERT INTO network_offer_price_history (offer_id, seller_tenant, original_network_product_id, kind, unit_price, buyer_tenant, changed_by)
  SELECT o.id, o.tenant_id, o.network_product_id, 'CONTRACT', CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE NEW.price END, v_buyer, _net_staff()
    FROM network_offers o WHERE o.id = v_off;
  RETURN NULL;
END $$;

CREATE OR REPLACE FUNCTION _net_hist_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN RAISE EXCEPTION 'Price history cannot be changed or deleted.' USING ERRCODE = '42501'; END $$;

DROP TRIGGER IF EXISTS network_offers_price_hist ON network_offers;
CREATE TRIGGER network_offers_price_hist AFTER INSERT OR UPDATE OF price_mode, network_price ON network_offers FOR EACH ROW EXECUTE FUNCTION _net_hist_offer();
DROP TRIGGER IF EXISTS network_breaks_price_hist ON network_offer_price_breaks;
CREATE TRIGGER network_breaks_price_hist AFTER INSERT ON network_offer_price_breaks FOR EACH ROW EXECUTE FUNCTION _net_hist_break();
DROP TRIGGER IF EXISTS network_contract_price_hist ON network_offer_buyer_prices;
CREATE TRIGGER network_contract_price_hist AFTER INSERT OR UPDATE OR DELETE ON network_offer_buyer_prices FOR EACH ROW EXECUTE FUNCTION _net_hist_contract();
DROP TRIGGER IF EXISTS network_history_no_change ON network_offer_price_history;
CREATE TRIGGER network_history_no_change BEFORE UPDATE OR DELETE ON network_offer_price_history FOR EACH ROW EXECUTE FUNCTION _net_hist_guard();
DROP TRIGGER IF EXISTS network_history_no_truncate ON network_offer_price_history;
CREATE TRIGGER network_history_no_truncate BEFORE TRUNCATE ON network_offer_price_history FOR EACH STATEMENT EXECUTE FUNCTION _net_hist_guard();

-- Backfill: offers that already exist get one BASE history row so their current price has a starting point (only if they have none yet).
INSERT INTO network_offer_price_history (offer_id, seller_tenant, original_network_product_id, kind, unit_price, changed_at)
SELECT o.id, o.tenant_id, o.network_product_id, 'BASE', o.network_price, o.updated_at
  FROM network_offers o
 WHERE o.price_mode = 'SHOW' AND o.network_price IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM network_offer_price_history h WHERE h.offer_id = o.id);

-- ============================================================ supplier side: price breaks, terms, publish ============================================================

CREATE OR REPLACE FUNCTION network_set_offer_price_breaks(p_offer_id uuid, p_tiers jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o network_offers; v_norm jsonb;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  SELECT * INTO o FROM network_offers WHERE id = p_offer_id AND tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Offer not found.' USING ERRCODE = '42501'; END IF;
  v_norm := _net_validate_tiers(p_tiers, o.min_order_qty, CASE WHEN o.price_mode = 'SHOW' THEN o.network_price END, o.price_mode);
  PERFORM _net_write_tiers(o.id, v_norm);
  PERFORM _net_audit(v_me, 'NETWORK_PRICE_BREAKS_SET', 'network_offers', o.id, jsonb_build_object('tiers', v_norm));
  RETURN jsonb_build_object('ok', true, 'count', jsonb_array_length(v_norm));
END $$;

-- Terms that are not part of the publish form's main fields. Every argument REPLACES the stored value (NULL clears it; units_per_sell_unit NULL means 1).
CREATE OR REPLACE FUNCTION network_set_offer_terms(
  p_offer_id uuid, p_order_multiple numeric DEFAULT NULL, p_valid_from date DEFAULT NULL, p_valid_until date DEFAULT NULL,
  p_delivery_terms text DEFAULT NULL, p_units_per_sell_unit numeric DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o network_offers; v_terms text := nullif(btrim(coalesce(p_delivery_terms, '')), '');
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  SELECT * INTO o FROM network_offers WHERE id = p_offer_id AND tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Offer not found.' USING ERRCODE = '42501'; END IF;
  IF p_order_multiple IS NOT NULL AND p_order_multiple <= 0 THEN RAISE EXCEPTION 'Order multiple must be more than zero.' USING ERRCODE = '22023'; END IF;
  IF p_order_multiple IS NOT NULL AND mod(o.min_order_qty, p_order_multiple) <> 0 THEN
    RAISE EXCEPTION 'Your smallest order (%) must be a multiple of %.', o.min_order_qty, p_order_multiple USING ERRCODE = '22023';
  END IF;
  IF p_valid_from IS NOT NULL AND p_valid_until IS NOT NULL AND p_valid_from > p_valid_until THEN RAISE EXCEPTION 'The offer cannot end before it starts.' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_units_per_sell_unit, 1) <= 0 THEN RAISE EXCEPTION 'Packs per selling unit must be more than zero.' USING ERRCODE = '22023'; END IF;
  IF v_terms IS NOT NULL AND length(v_terms) > 500 THEN RAISE EXCEPTION 'Delivery terms are too long (500 characters at most).' USING ERRCODE = '22023'; END IF;
  UPDATE network_offers SET order_multiple = p_order_multiple, valid_from = p_valid_from, valid_until = p_valid_until, delivery_terms = v_terms,
         units_per_sell_unit = coalesce(p_units_per_sell_unit, 1), updated_at = now() WHERE id = o.id;
  PERFORM _net_audit(v_me, 'NETWORK_OFFER_TERMS_SET', 'network_offers', o.id,
                     jsonb_build_object('order_multiple', p_order_multiple, 'valid_from', p_valid_from, 'valid_until', p_valid_until, 'units_per_sell_unit', coalesce(p_units_per_sell_unit, 1)));
  RETURN jsonb_build_object('ok', true);
END $$;

DROP FUNCTION IF EXISTS network_publish_offer(uuid, text, numeric, numeric, boolean, boolean, text[], integer, numeric, text, uuid);
CREATE OR REPLACE FUNCTION network_publish_offer(
  p_product_id uuid, p_price_mode text, p_network_price numeric, p_min_order_qty numeric, p_show_stock boolean,
  p_accept_new_buyers boolean, p_delivery_areas text[], p_delivery_days integer, p_delivery_fee numeric, p_notes text,
  p_network_product_id uuid DEFAULT NULL, p_price_breaks jsonb DEFAULT NULL      -- NULL keeps the existing price breaks; '[]' removes them
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_id uuid; v_other uuid; v_moq numeric := coalesce(p_min_order_qty, 1); v_mult numeric; v_tiers jsonb; v_norm jsonb; v_price numeric;
BEGIN
  PERFORM pos_require('products.manage');
  v_me := _net_me();
  IF p_price_mode NOT IN ('SHOW','REQUEST') THEN RAISE EXCEPTION 'Choose to show a price or to let buyers request one.' USING ERRCODE = '22023'; END IF;
  IF p_price_mode = 'SHOW' AND (p_network_price IS NULL OR p_network_price <= 0) THEN
    RAISE EXCEPTION 'Enter a price greater than zero, or choose "Request price".' USING ERRCODE = '22023';
  END IF;
  IF v_moq <= 0 THEN RAISE EXCEPTION 'Minimum order must be more than zero.' USING ERRCODE = '22023'; END IF;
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

  -- the new price / minimum must still fit the price breaks (the new ones if sent, otherwise the ones already stored)
  SELECT id, order_multiple INTO v_id, v_mult FROM network_offers WHERE tenant_id = v_me AND product_id = p_product_id;
  IF v_mult IS NOT NULL AND mod(v_moq, v_mult) <> 0 THEN
    RAISE EXCEPTION 'Your smallest order (%) must be a multiple of %. Change the order multiple first.', v_moq, v_mult USING ERRCODE = '22023';
  END IF;
  v_tiers := CASE WHEN p_price_breaks IS NOT NULL THEN p_price_breaks WHEN v_id IS NOT NULL THEN _net_tiers_json(v_id) ELSE '[]'::jsonb END;
  v_price := CASE WHEN p_price_mode = 'SHOW' THEN p_network_price END;
  v_norm := _net_validate_tiers(v_tiers, v_moq, v_price, p_price_mode);

  INSERT INTO network_offers (tenant_id, product_id, status, price_mode, network_price, min_order_qty, show_stock, accept_new_buyers,
                              delivery_areas, delivery_days, delivery_fee, notes, created_by, network_product_id)
  VALUES (v_me, p_product_id, 'ACTIVE', p_price_mode, v_price, v_moq,
          coalesce(p_show_stock, false), coalesce(p_accept_new_buyers, true), coalesce(p_delivery_areas, '{}'), p_delivery_days,
          coalesce(p_delivery_fee, 0), nullif(btrim(p_notes), ''), _net_staff(), p_network_product_id)
  ON CONFLICT (tenant_id, product_id) DO UPDATE SET
    status = CASE WHEN network_offers.status = 'REMOVED' THEN 'ACTIVE' ELSE network_offers.status END,
    price_mode = EXCLUDED.price_mode, network_price = EXCLUDED.network_price, min_order_qty = EXCLUDED.min_order_qty,
    show_stock = EXCLUDED.show_stock, accept_new_buyers = EXCLUDED.accept_new_buyers, delivery_areas = EXCLUDED.delivery_areas,
    delivery_days = EXCLUDED.delivery_days, delivery_fee = EXCLUDED.delivery_fee, notes = EXCLUDED.notes, updated_at = now(),
    network_product_id = coalesce(EXCLUDED.network_product_id, network_offers.network_product_id)
  RETURNING id INTO v_id;
  IF p_price_breaks IS NOT NULL THEN PERFORM _net_write_tiers(v_id, v_norm); END IF;
  PERFORM _net_audit(v_me, 'NETWORK_OFFER_PUBLISHED', 'network_offers', v_id,
                     jsonb_build_object('product_id', p_product_id, 'price_mode', p_price_mode, 'network_price', p_network_price, 'network_product_id', p_network_product_id,
                                        'price_breaks', CASE WHEN p_price_breaks IS NOT NULL THEN v_norm END));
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
      'network_product_id', o.network_product_id, 'catalogue', CASE WHEN o.network_product_id IS NULL THEN NULL ELSE _net_product_json(o.network_product_id) END,
      'order_multiple', o.order_multiple, 'valid_from', o.valid_from, 'valid_until', o.valid_until, 'delivery_terms', o.delivery_terms,
      'units_per_sell_unit', o.units_per_sell_unit, 'price_breaks', _net_tiers_json(o.id)) ORDER BY p.name)
    FROM network_offers o JOIN lb_products p ON p.id = o.product_id WHERE o.tenant_id = v_me AND o.status <> 'REMOVED'), '[]'::jsonb);
END $$;

-- ============================================================ find stock (buyer): price at the quantity asked ============================================================
-- p_quantity NULL: every offer is shown at its own smallest order (as before). With a quantity, price / est_total_at_min / price_per_base reflect the
-- tier at that quantity (never below the offer's smallest order: below_min says so). The price comes ONLY from _net_price_for.

DROP FUNCTION IF EXISTS network_search_offers(text, text, text, integer, integer, uuid, uuid, boolean, boolean, uuid, uuid);
CREATE OR REPLACE FUNCTION network_search_offers(
  p_query text DEFAULT NULL, p_category text DEFAULT NULL, p_sort text DEFAULT 'relevance', p_limit integer DEFAULT 30, p_offset integer DEFAULT 0,
  p_brand_id uuid DEFAULT NULL, p_supplier uuid DEFAULT NULL, p_in_stock_only boolean DEFAULT false, p_orderable_only boolean DEFAULT false,
  p_network_product_id uuid DEFAULT NULL, p_network_category_id uuid DEFAULT NULL, p_quantity numeric DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_q text := lower(btrim(coalesce(p_query, ''))); v_g text := _net_gtin14(btrim(coalesce(p_query, '')));
        v_lim integer := least(greatest(coalesce(p_limit, 30), 1), 100); v_res jsonb; v_today date := _net_today();
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  IF p_quantity IS NOT NULL AND p_quantity <= 0 THEN RAISE EXCEPTION 'Quantity must be more than zero.' USING ERRCODE = '22023'; END IF;
  WITH base AS (
    SELECT o.id AS offer_id, o.tenant_id AS supplier_tenant, t.business_name AS supplier_name, p.name AS product_name, p.image_url,
           c.name AS category, u.name AS unit_name, u.code AS unit_code, o.price_mode, o.network_price,
           o.min_order_qty, o.order_multiple, o.valid_from, o.valid_until, o.delivery_terms, o.show_stock, o.accept_new_buyers,
           o.delivery_areas, o.delivery_days, o.delivery_fee, o.notes,
           p.track_inventory, coalesce(p.reorder_level, 0) AS reorder_level, _net_available(o.tenant_id, p.id) AS avail,
           (SELECT max(i.last_movement_at) FROM lb_inventory i WHERE i.tenant_id = o.tenant_id AND i.product_id = p.id) AS stock_as_of,
           _net_connected(v_me, o.tenant_id) AS connected,
           np.id AS network_product_id, np.network_code, nb.name AS brand, nb.id AS brand_id, np.name AS catalogue_name, np.variant,
           np.net_content_qty, np.net_content_unit, np.pack_type, np.units_per_pack, nu.dimension AS base_dimension,
           np.net_content_qty * nu.to_base_factor * np.units_per_pack * o.units_per_sell_unit AS base_per_sell_unit,
           qq.q AS qty_used, pr.unit_price AS price_now, pr.line_total, pr.source AS price_source, pr.tier_min_qty, pr.problem AS qty_problem, pr.qty_needed,
           (SELECT jsonb_agg(jsonb_build_object('min_qty', b.min_qty, 'unit_price', b.unit_price, 'valid_until', b.valid_until) ORDER BY b.min_qty)
              FROM network_offer_price_breaks b
             WHERE b.offer_id = o.id AND o.price_mode = 'SHOW'
               AND (b.valid_from IS NULL OR b.valid_from <= v_today) AND (b.valid_until IS NULL OR b.valid_until >= v_today)) AS price_breaks
    FROM network_offers o
    JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
    JOIN lb_products p ON p.id = o.product_id AND p.tenant_id = o.tenant_id AND p.is_active::text = 'active'
    LEFT JOIN lb_product_categories c ON c.id = p.category_id
    LEFT JOIN lb_product_units u ON u.id = p.unit_id
    LEFT JOIN network_products np ON np.id = o.network_product_id AND np.status IN ('PENDING_REVIEW','ACTIVE')
    LEFT JOIN network_brands nb ON nb.id = np.brand_id
    LEFT JOIN network_units nu ON nu.code = np.net_content_unit
    CROSS JOIN LATERAL (SELECT greatest(coalesce(p_quantity, o.min_order_qty), o.min_order_qty) AS q) qq
    CROSS JOIN LATERAL _net_price_for(o.id, v_me, qq.q, v_today) pr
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
      AND (NOT coalesce(p_orderable_only, false) OR ((o.accept_new_buyers OR _net_connected(v_me, o.tenant_id)) AND NOT coalesce(pr.problem IN ('EXPIRED','NOT_STARTED'), false)))
  ), ranked AS (
    SELECT s.*, row_number() OVER (ORDER BY
        CASE WHEN p_sort = 'price'      THEN s.price_now END ASC NULLS LAST,
        CASE WHEN p_sort = 'unit_price' THEN s.price_now / nullif(s.base_per_sell_unit, 0) END ASC NULLS LAST,
        CASE WHEN p_sort = 'delivery'   THEN s.delivery_days END ASC NULLS LAST,
        CASE WHEN p_sort = 'moq'        THEN s.min_order_qty END ASC,
        s.product_name, s.supplier_name, s.offer_id) AS rn
    FROM base s
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
      'offer_id', r.offer_id, 'supplier_tenant', r.supplier_tenant, 'supplier_name', r.supplier_name, 'product_name', r.product_name,
      'image_url', r.image_url, 'category', r.category, 'unit', coalesce(r.unit_name, r.unit_code),
      'price_mode', r.price_mode, 'price', r.price_now, 'price_is_special', r.price_source = 'CONTRACT',
      'min_order_qty', r.min_order_qty, 'delivery_days', r.delivery_days, 'delivery_fee', r.delivery_fee, 'delivery_areas', r.delivery_areas,
      'est_total_at_min', CASE WHEN r.price_now IS NULL THEN NULL ELSE r.line_total + r.delivery_fee END,
      'stock', _net_stock_band(r.show_stock, r.track_inventory, r.avail, r.reorder_level),
      'stock_as_of', CASE WHEN r.show_stock THEN r.stock_as_of END,
      'can_order', (r.accept_new_buyers OR r.connected) AND NOT coalesce(r.qty_problem IN ('EXPIRED','NOT_STARTED'), false),
      'connected', r.connected, 'notes', r.notes,
      -- shared catalogue fields (null for offers not yet linked)
      'network_product_id', r.network_product_id, 'network_code', r.network_code, 'brand', r.brand, 'brand_id', r.brand_id,
      'catalogue_name', r.catalogue_name, 'variant', r.variant, 'net_content_qty', r.net_content_qty, 'net_content_unit', r.net_content_unit,
      'pack_type', r.pack_type, 'units_per_pack', r.units_per_pack, 'base_dimension', r.base_dimension,
      'price_per_base', CASE WHEN r.price_now IS NULL OR r.base_per_sell_unit IS NULL THEN NULL ELSE round(r.price_now / r.base_per_sell_unit, 6) END,
      -- pricing (phase56)
      'quote_qty', r.qty_used, 'below_min', p_quantity IS NOT NULL AND p_quantity < r.min_order_qty, 'price_source', r.price_source,
      'tier_min_qty', r.tier_min_qty, 'price_breaks', coalesce(r.price_breaks, '[]'::jsonb), 'order_multiple', r.order_multiple,
      'qty_problem', CASE WHEN r.qty_problem = 'NOT_MULTIPLE' THEN r.qty_problem END, 'qty_needed', CASE WHEN r.qty_problem = 'NOT_MULTIPLE' THEN r.qty_needed END,
      'offer_state', CASE WHEN r.qty_problem IN ('EXPIRED','NOT_STARTED') THEN r.qty_problem END,
      'valid_from', r.valid_from, 'valid_until', r.valid_until, 'delivery_terms', r.delivery_terms
    ) ORDER BY r.rn), '[]'::jsonb)
  INTO v_res FROM ranked r WHERE r.rn > greatest(coalesce(p_offset, 0), 0) AND r.rn <= greatest(coalesce(p_offset, 0), 0) + v_lim;
  RETURN v_res;
END $$;

-- ============================================================ compare (buyer): 2 to 4 offers at one quantity ============================================================
-- The server decides everything shown, including which row is best. NO overall winner: each row is judged on its own, unknown values never win,
-- an offer that cannot be bought at the quantity (below its minimum, or not a multiple) never wins a price row, and a row is only marked when
-- at least two offers can be compared on it. Pack sizes are compared per base unit (kg / L / piece / m) and only within the same dimension.

CREATE OR REPLACE FUNCTION network_compare_offers(p_offer_ids uuid[], p_quantity numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_ids uuid[]; v_n integer; v_found integer; v_today date := _net_today(); v_res jsonb;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  IF p_quantity IS NOT NULL AND p_quantity <= 0 THEN RAISE EXCEPTION 'Quantity must be more than zero.' USING ERRCODE = '22023'; END IF;
  SELECT array_agg(x.id ORDER BY x.ord) INTO v_ids FROM (SELECT id, min(ord) AS ord FROM unnest(coalesce(p_offer_ids, '{}'::uuid[])) WITH ORDINALITY AS u(id, ord) WHERE id IS NOT NULL GROUP BY id) x;
  v_n := coalesce(array_length(v_ids, 1), 0);
  IF v_n < 2 OR v_n > 4 THEN RAISE EXCEPTION 'Choose between 2 and 4 different offers to compare.' USING ERRCODE = '22023'; END IF;

  SELECT count(*) INTO v_found FROM network_offers o
    JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
    JOIN lb_products p ON p.id = o.product_id AND p.tenant_id = o.tenant_id AND p.is_active::text = 'active'
   WHERE o.id = ANY (v_ids) AND o.status = 'ACTIVE' AND o.tenant_id <> v_me;
  IF v_found <> v_n THEN RAISE EXCEPTION 'One of these offers is no longer available.' USING ERRCODE = 'P0411'; END IF;

  WITH cand AS (
    SELECT i.ord, o.id AS offer_id, o.tenant_id AS supplier_tenant, t.business_name AS supplier_name, p.name AS product_name,
           coalesce(u.name, u.code) AS unit, o.price_mode, o.min_order_qty, o.order_multiple, o.delivery_days, o.delivery_fee, o.delivery_terms, o.valid_until,
           o.accept_new_buyers, _net_connected(v_me, o.tenant_id) AS connected,
           _net_stock_band(o.show_stock, p.track_inventory, _net_available(o.tenant_id, p.id), coalesce(p.reorder_level, 0)) AS stock,
           np.id AS network_product_id, nb.name AS brand, np.name AS catalogue_name, np.variant, np.net_content_qty, np.net_content_unit, np.pack_type, np.units_per_pack,
           nu.dimension AS base_dimension, np.net_content_qty * nu.to_base_factor * np.units_per_pack * o.units_per_sell_unit AS base_per_sell_unit,
           qq.q AS qty_used, pr.unit_price, pr.source AS price_source, pr.tier_min_qty, pr.problem, pr.qty_needed,
           (pr.problem IS NULL AND pr.unit_price IS NOT NULL) AS priced,
           CASE WHEN pr.problem IS NULL AND pr.unit_price IS NOT NULL THEN pr.line_total END AS line_total
    FROM unnest(v_ids) WITH ORDINALITY AS i(id, ord)
    JOIN network_offers o ON o.id = i.id
    JOIN pos_tenants t ON t.id = o.tenant_id
    JOIN lb_products p ON p.id = o.product_id
    LEFT JOIN lb_product_units u ON u.id = p.unit_id
    LEFT JOIN network_products np ON np.id = o.network_product_id AND np.status IN ('PENDING_REVIEW','ACTIVE')
    LEFT JOIN network_brands nb ON nb.id = np.brand_id
    LEFT JOIN network_units nu ON nu.code = np.net_content_unit
    CROSS JOIN LATERAL (SELECT coalesce(p_quantity, o.min_order_qty) AS q) qq
    CROSS JOIN LATERAL _net_price_for(o.id, v_me, qq.q, v_today) pr
  ), shaped AS (
    SELECT r.*, CASE WHEN r.line_total IS NULL THEN NULL ELSE r.line_total + r.delivery_fee END AS est_total,
           CASE WHEN r.priced AND r.base_per_sell_unit IS NOT NULL THEN round(r.unit_price / r.base_per_sell_unit, 6) END AS price_per_base
    FROM cand r
  ), marked AS (
    SELECT s.*,
      count(s.est_total) OVER ()                                    AS n_tot,  min(s.est_total) OVER ()                                    AS m_tot,
      count(s.price_per_base) OVER (PARTITION BY s.base_dimension)  AS n_pb,   min(s.price_per_base) OVER (PARTITION BY s.base_dimension)  AS m_pb,
      count(s.delivery_days) OVER ()                                AS n_dl,   min(s.delivery_days) OVER ()                                AS m_dl,
      min(s.min_order_qty) OVER ()                                  AS m_moq
    FROM shaped s
  )
  SELECT jsonb_build_object('quantity', p_quantity, 'offers', jsonb_agg(jsonb_build_object(
      'offer_id', m.offer_id, 'supplier_tenant', m.supplier_tenant, 'supplier_name', m.supplier_name, 'product_name', m.product_name, 'unit', m.unit,
      'price_mode', m.price_mode, 'quote_qty', m.qty_used,
      'price', CASE WHEN m.problem IS NULL THEN m.unit_price END, 'price_is_special', m.price_source = 'CONTRACT' AND m.problem IS NULL,
      'tier_min_qty', CASE WHEN m.problem IS NULL THEN m.tier_min_qty END,
      'line_total', m.line_total, 'delivery_fee', m.delivery_fee, 'est_total', m.est_total,
      'problem', m.problem, 'qty_needed', m.qty_needed,
      'min_order_qty', m.min_order_qty, 'order_multiple', m.order_multiple, 'delivery_days', m.delivery_days, 'delivery_terms', m.delivery_terms, 'valid_until', m.valid_until,
      'stock', m.stock, 'can_order', (m.accept_new_buyers OR m.connected) AND NOT coalesce(m.problem IN ('EXPIRED','NOT_STARTED'), false),
      'network_product_id', m.network_product_id, 'brand', m.brand, 'catalogue_name', m.catalogue_name, 'variant', m.variant,
      'net_content_qty', m.net_content_qty, 'net_content_unit', m.net_content_unit, 'pack_type', m.pack_type, 'units_per_pack', m.units_per_pack,
      'base_dimension', m.base_dimension, 'price_per_base', m.price_per_base,
      'best', jsonb_build_object(
        'total',     m.n_tot >= 2 AND m.est_total IS NOT NULL AND m.est_total = m.m_tot,
        'per_base',  m.n_pb  >= 2 AND m.price_per_base IS NOT NULL AND m.price_per_base = m.m_pb,
        'delivery',  m.n_dl  >= 2 AND m.delivery_days IS NOT NULL AND m.delivery_days = m.m_dl,
        'moq',       m.min_order_qty = m.m_moq)
    ) ORDER BY m.ord)) INTO v_res FROM marked m;
  RETURN v_res;
END $$;

-- ============================================================ price history ============================================================
-- Exactly one of p_network_product_id (every seller of that shared product) or p_offer_id (one offer). Public rows: normal price and price breaks.
-- CONTRACT rows are returned only to the buyer they belong to and to the seller who set them; the other buyers never see them.
-- market = {sellers, min, max, median} of each seller's latest normal price in the window, and ONLY when at least 3 sellers contribute.

CREATE OR REPLACE FUNCTION network_price_history(p_network_product_id uuid DEFAULT NULL, p_offer_id uuid DEFAULT NULL, p_months integer DEFAULT 24) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_months integer := least(greatest(coalesce(p_months, 24), 1), 120); v_since timestamptz; v_series jsonb; v_market jsonb;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view', 'products.manage');
  v_me := _net_me();
  IF (p_network_product_id IS NULL) = (p_offer_id IS NULL) THEN RAISE EXCEPTION 'Ask for one product or one offer.' USING ERRCODE = '22023'; END IF;
  v_since := now() - make_interval(months => v_months);
  IF p_offer_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM network_offers o JOIN pos_tenants t ON t.id = o.tenant_id AND t.status = 'approved'
                    WHERE o.id = p_offer_id AND (o.tenant_id = v_me OR o.status = 'ACTIVE')) THEN
      RAISE EXCEPTION 'Offer not found.' USING ERRCODE = '42501';
    END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM network_products WHERE id = p_network_product_id AND status IN ('PENDING_REVIEW','ACTIVE')) THEN
    RAISE EXCEPTION 'Product not found.' USING ERRCODE = '42501';
  END IF;

  WITH hist AS (
    SELECT h.id, h.offer_id, h.seller_tenant, h.kind, h.min_qty, h.unit_price, h.buyer_tenant, h.changed_at, t.business_name AS supplier_name, (h.seller_tenant = v_me) AS own
      FROM network_offer_price_history h
      JOIN pos_tenants t ON t.id = h.seller_tenant AND t.status = 'approved'
     WHERE h.changed_at >= v_since
       AND ((p_offer_id IS NOT NULL AND h.offer_id = p_offer_id)
            OR (p_network_product_id IS NOT NULL AND (h.original_network_product_id = p_network_product_id
                OR h.offer_id IN (SELECT id FROM network_offers WHERE network_product_id = p_network_product_id))))
       AND (h.kind IN ('BASE','TIER','TIERS_CLEARED') OR h.seller_tenant = v_me OR h.buyer_tenant = v_me)
  ), latest AS (
    SELECT DISTINCT ON (x.seller_tenant) x.seller_tenant, x.unit_price FROM hist x WHERE x.kind = 'BASE' ORDER BY x.seller_tenant, x.changed_at DESC, x.id DESC
  ), priced AS (SELECT * FROM latest WHERE unit_price IS NOT NULL)
  SELECT coalesce((SELECT jsonb_agg(jsonb_build_object(
            'at', x.changed_at, 'kind', x.kind, 'min_qty', x.min_qty, 'unit_price', x.unit_price, 'offer_id', x.offer_id,
            'supplier_name', x.supplier_name, 'own', x.own,
            'buyer_tenant', CASE WHEN x.kind = 'CONTRACT' AND x.own THEN x.buyer_tenant END) ORDER BY x.changed_at, x.id) FROM hist x), '[]'::jsonb),
         (SELECT CASE WHEN count(*) >= 3 THEN jsonb_build_object('sellers', count(*), 'min', min(unit_price), 'max', max(unit_price),
                                                                 'median', percentile_cont(0.5) WITHIN GROUP (ORDER BY unit_price)) END FROM priced)
    INTO v_series, v_market;

  RETURN jsonb_build_object('months', v_months, 'series', v_series, 'market', v_market);
END $$;

-- ============================================================ orders: place (buyer) -- same rules as phase36, price from _net_price_for ============================================================

CREATE OR REPLACE FUNCTION network_submit_order(
  p_client_reference text, p_lines jsonb, p_delivery_method text, p_delivery_address text, p_note text, p_expected_total numeric DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_buyer uuid; v_prev jsonb; v_supplier uuid; v_n_off integer; v_n_sup integer; v_order uuid; v_ref text; v_buyer_name text; v_supplier_name text;
  r record; o network_offers; p record; pr network_price_quote; v_avail numeric; v_fee numeric := 0; v_sub numeric := 0; v_pending boolean := false;
  v_unit text; v_connected boolean; v_total numeric; v_today date := _net_today();
BEGIN
  PERFORM pos_require('purchases.create');
  v_buyer := _net_me();
  IF p_delivery_method NOT IN ('DELIVERY','COLLECTION') THEN RAISE EXCEPTION 'Choose delivery or collection.' USING ERRCODE = '22023'; END IF;
  IF p_delivery_method = 'DELIVERY' AND coalesce(btrim(p_delivery_address), '') = '' THEN RAISE EXCEPTION 'Enter where the goods should be delivered.' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 OR jsonb_array_length(p_lines) > 50 THEN
    RAISE EXCEPTION 'An order needs between 1 and 50 lines.' USING ERRCODE = '22023';
  END IF;
  v_prev := _pos_claim_op('network_order', p_client_reference,
            md5(concat_ws('|', p_lines::text, p_delivery_method, coalesce(btrim(p_delivery_address), ''), coalesce(btrim(p_note), ''), coalesce(p_expected_total::text, ''))));
  IF v_prev IS NOT NULL THEN RETURN v_prev; END IF;

  -- merge duplicate offers into one line each (so the price break is decided on the TOTAL quantity of that offer); quantities must be positive numbers
  CREATE TEMP TABLE IF NOT EXISTS _net_in (offer_id uuid PRIMARY KEY, qty numeric NOT NULL) ON COMMIT DROP;
  DELETE FROM _net_in;
  FOR r IN SELECT (e ->> 'offer_id')::uuid AS offer_id, (e ->> 'quantity')::numeric AS qty FROM jsonb_array_elements(p_lines) e LOOP
    IF r.offer_id IS NULL OR r.qty IS NULL OR r.qty <= 0 THEN RAISE EXCEPTION 'Every line needs an offer and a quantity above zero.' USING ERRCODE = '22023'; END IF;
    INSERT INTO _net_in (offer_id, qty) VALUES (r.offer_id, r.qty) ON CONFLICT (offer_id) DO UPDATE SET qty = _net_in.qty + EXCLUDED.qty;
  END LOOP;

  SELECT count(*), count(DISTINCT o2.tenant_id), min(o2.tenant_id::text)::uuid INTO v_n_off, v_n_sup, v_supplier
    FROM _net_in i JOIN network_offers o2 ON o2.id = i.offer_id;
  IF v_n_off <> (SELECT count(*) FROM _net_in) THEN RAISE EXCEPTION 'One of the offers is no longer available.' USING ERRCODE = 'P0411'; END IF;
  IF v_n_sup <> 1 THEN RAISE EXCEPTION 'One order can only contain products from one supplier.' USING ERRCODE = '22023'; END IF;
  IF v_supplier = v_buyer THEN RAISE EXCEPTION 'You cannot order from your own business.' USING ERRCODE = '22023'; END IF;
  SELECT business_name INTO v_buyer_name FROM pos_tenants WHERE id = v_buyer AND status = 'approved';
  IF v_buyer_name IS NULL THEN RAISE EXCEPTION 'Your business is not approved to order on the network.' USING ERRCODE = '42501'; END IF;
  SELECT business_name INTO v_supplier_name FROM pos_tenants WHERE id = v_supplier AND status = 'approved';
  IF v_supplier_name IS NULL THEN RAISE EXCEPTION 'That supplier is not available.' USING ERRCODE = 'P0411'; END IF;
  v_connected := _net_connected(v_buyer, v_supplier);

  v_ref := 'NET-' || to_char(now(), 'YYMM') || '-' || lpad(nextval('network_order_seq')::text, 6, '0');
  INSERT INTO network_orders (order_ref, buyer_tenant, supplier_tenant, buyer_name, supplier_name, client_reference, delivery_method, delivery_address, buyer_note, created_by)
  VALUES (v_ref, v_buyer, v_supplier, v_buyer_name, v_supplier_name, p_client_reference, p_delivery_method, nullif(btrim(p_delivery_address), ''), nullif(btrim(p_note), ''), _net_staff())
  RETURNING id INTO v_order;

  FOR r IN SELECT i.offer_id, i.qty FROM _net_in i ORDER BY i.offer_id LOOP
    SELECT * INTO o FROM network_offers WHERE id = r.offer_id;
    SELECT lp.id, lp.name, lp.track_inventory, lp.is_active::text AS act, u.name AS uname, u.code AS ucode INTO p
      FROM lb_products lp LEFT JOIN lb_product_units u ON u.id = lp.unit_id WHERE lp.id = o.product_id AND lp.tenant_id = o.tenant_id;
    IF o.status <> 'ACTIVE' OR p.id IS NULL OR p.act <> 'active' THEN RAISE EXCEPTION '"%" is no longer on offer.', coalesce(p.name, 'An item') USING ERRCODE = 'P0411'; END IF;
    IF NOT (o.accept_new_buyers OR v_connected) THEN RAISE EXCEPTION 'This supplier only takes orders from connected businesses. Send a connection request first.' USING ERRCODE = 'P0411'; END IF;
    -- price, minimum, multiple and validity are decided HERE by the one pricing rule, never taken from the browser
    pr := _net_price_for(o.id, v_buyer, r.qty, v_today);
    IF pr.problem = 'EXPIRED' THEN RAISE EXCEPTION 'The offer for "%" has ended.', p.name USING ERRCODE = 'P0411'; END IF;
    IF pr.problem = 'NOT_STARTED' THEN RAISE EXCEPTION 'The offer for "%" has not started yet.', p.name USING ERRCODE = 'P0411'; END IF;
    IF pr.problem = 'BELOW_MIN' THEN RAISE EXCEPTION 'The minimum order for "%" is %.', p.name, o.min_order_qty USING ERRCODE = '22023'; END IF;
    IF pr.problem = 'NOT_MULTIPLE' THEN RAISE EXCEPTION '"%" must be ordered in multiples of % (for example %).', p.name, o.order_multiple, pr.qty_needed USING ERRCODE = '22023'; END IF;
    IF p.track_inventory THEN
      v_avail := _net_available(o.tenant_id, p.id);
      IF v_avail < r.qty THEN
        RAISE EXCEPTION '%', CASE WHEN o.show_stock THEN format('Only %s of "%s" available right now.', v_avail, p.name) ELSE format('Not enough stock of "%s" right now.', p.name) END USING ERRCODE = 'P0412';
      END IF;
    END IF;
    v_unit := coalesce(p.uname, p.ucode);
    INSERT INTO network_order_lines (order_id, offer_id, supplier_product_id, product_name, unit_label, unit_price, qty_ordered) VALUES (v_order, o.id, p.id, p.name, v_unit, pr.unit_price, r.qty);
    IF pr.unit_price IS NULL THEN v_pending := true; ELSE v_sub := v_sub + pr.line_total; END IF;
    v_fee := greatest(v_fee, o.delivery_fee);
  END LOOP;

  IF p_delivery_method = 'COLLECTION' THEN v_fee := 0; END IF;
  v_total := CASE WHEN v_pending THEN NULL ELSE v_sub + v_fee END;
  IF p_expected_total IS NOT NULL AND v_total IS NOT NULL AND abs(p_expected_total - v_total) > 0.005 THEN
    RAISE EXCEPTION 'The price has changed. Please check the new total.' USING ERRCODE = 'P0410', DETAIL = v_total::text;   -- rolls back the order AND the claim
  END IF;
  UPDATE network_orders SET subtotal = CASE WHEN v_pending THEN NULL ELSE v_sub END, delivery_fee = v_fee, total = v_total, price_pending = v_pending WHERE id = v_order;
  PERFORM _net_event(v_order, v_buyer, 'SUBMITTED', jsonb_build_object('order_ref', v_ref, 'lines', v_n_off, 'total', v_total));
  RETURN _pos_finish_op(p_client_reference, jsonb_build_object('order_id', v_order, 'order_ref', v_ref, 'status', 'AWAITING_CONFIRMATION', 'total', v_total, 'price_pending', v_pending));
END $$;

-- ============================================================ quote one offer at a quantity (the order sheet) ============================================================
-- Same rule as everything else (_net_price_for). Lets the order sheet show the real price as the buyer types a quantity, without any price logic in the browser.
CREATE OR REPLACE FUNCTION network_quote_offer(p_offer_id uuid, p_quantity numeric) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o network_offers; pr network_price_quote; v_conn boolean;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view');
  v_me := _net_me();
  IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Quantity must be more than zero.' USING ERRCODE = '22023'; END IF;
  SELECT x.* INTO o FROM network_offers x JOIN pos_tenants t ON t.id = x.tenant_id AND t.status = 'approved'
    JOIN lb_products p ON p.id = x.product_id AND p.tenant_id = x.tenant_id AND p.is_active::text = 'active'
   WHERE x.id = p_offer_id AND x.status = 'ACTIVE' AND x.tenant_id <> v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'This offer is no longer available.' USING ERRCODE = 'P0411'; END IF;
  pr := _net_price_for(o.id, v_me, p_quantity, _net_today());
  v_conn := _net_connected(v_me, o.tenant_id);
  RETURN jsonb_build_object('quantity', p_quantity, 'price', pr.unit_price, 'line_total', pr.line_total, 'price_source', pr.source,
    'price_is_special', pr.source = 'CONTRACT', 'tier_min_qty', pr.tier_min_qty, 'problem', pr.problem, 'qty_needed', pr.qty_needed,
    'delivery_fee', o.delivery_fee, 'can_order', (o.accept_new_buyers OR v_conn) AND NOT coalesce(pr.problem IN ('EXPIRED','NOT_STARTED'), false));
END $$;

-- ============================================================ who may call what ============================================================
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY[
    '_net_today()', '_net_stock_band(boolean,boolean,numeric,numeric)', '_net_price_for(uuid,uuid,numeric,date)', '_net_validate_tiers(jsonb,numeric,numeric,text)',
    '_net_tiers_json(uuid)', '_net_write_tiers(uuid,jsonb)', '_net_hist_offer()', '_net_hist_break()', '_net_hist_contract()', '_net_hist_guard()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY[
    'network_set_offer_price_breaks(uuid,jsonb)', 'network_set_offer_terms(uuid,numeric,date,date,text,numeric)',
    'network_publish_offer(uuid,text,numeric,numeric,boolean,boolean,text[],integer,numeric,text,uuid,jsonb)', 'network_my_offers()',
    'network_search_offers(text,text,text,integer,integer,uuid,uuid,boolean,boolean,uuid,uuid,numeric)',
    'network_compare_offers(uuid[],numeric)', 'network_price_history(uuid,uuid,integer)', 'network_quote_offer(uuid,numeric)',
    'network_submit_order(text,jsonb,text,text,text,numeric)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
