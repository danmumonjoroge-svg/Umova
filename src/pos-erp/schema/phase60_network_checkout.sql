-- phase60_network_checkout.sql   (Umova Supply Chain Network, Phase 5: the delivery quote goes onto the order)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read "BEFORE YOU RUN" first.
-- Blueprint: NETWORK_EXPANSION_PHASE1_AUDIT.md, Section 5.12 (checkout), 7.11 order. Needs phase59.
--
-- WHAT IT DOES
--   * A buyer can place a delivery order WITH a delivery quote (network_submit_order_quoted). The order then carries the delivery charge the
--     platform worked out, instead of the supplier's flat delivery_fee. The quote must be the buyer's own, not expired, for the same supplier,
--     for exactly the same items and quantities, still describe the same goods total, and not be used before. Otherwise error P0414 and
--     nothing is created. The quote can only be used once (a unique index).
--   * The order keeps a full copy of the quote (locked table network_order_delivery), including what the supplier bears when delivery is free.
--   * network_order_delivery_view(order_id): the buyer sees the same breakdown the quote showed; the supplier sees what they need to dispatch
--     (vehicle, count, load, distance, what the buyer was charged, what the supplier bears). Neither sees rates, the policy, the other
--     party's coordinates or place names. (Name differs from the table on purpose.)
--   * network_submit_order (6 arguments) keeps its signature and behaviour exactly. Both it and the new function call one internal core
--     (_net_submit_order_core), so there is one copy of the order rules. The idempotency key hash of an order without a quote is unchanged.
--   * 1 new locked table, 1 new nullable column on network_orders, 3 new functions (1 internal), 1 replaced (network_submit_order).
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * It does not FORCE a quote. An order without one works exactly as before (seller's flat delivery_fee). Forcing it needs the owner's
--     decision (D-numbers not supplied) and a real distance source; until then most quotes cannot be priced.
--   * network_confirm_order is not changed: when a supplier changes a quantity at confirmation the delivery charge stays the quoted one.
--   * Search and compare estimates still add the supplier's flat fee (phase56 behaviour). Not touched.
--   * No shipment, tracking, invoice or payment (later phases).
--
-- BEFORE YOU RUN: phase35, 36, 55, 56, 57 and 59 must be applied. Do NOT re-run phase36, phase55 or phase56 afterwards (they recreate the old
--   network_submit_order body without quotes). Re-running this file is safe. It stops with a clear message if a dependency is missing.
--
-- ROLLBACK: restore network_submit_order from phase56 (re-run its function), then
--   DROP FUNCTION network_submit_order_quoted(text,jsonb,uuid,text,text,numeric); DROP FUNCTION network_order_delivery_view(uuid); DROP FUNCTION _net_submit_order_core(text,jsonb,text,text,text,numeric,uuid);
--   ALTER TABLE network_orders DROP COLUMN delivery_quote_id; DROP TABLE network_order_delivery;   (only if no quoted order exists you want to keep)

DO $$ BEGIN
  IF to_regclass('public.network_delivery_quotes') IS NULL OR to_regprocedure('network_quote_delivery(jsonb,text,uuid,numeric,numeric,text,text)') IS NULL THEN
    RAISE EXCEPTION 'phase60 needs phase59 (delivery quotes). Apply phase59 first.';
  END IF;
  IF to_regprocedure('_net_price_for(uuid,uuid,numeric,date)') IS NULL OR to_regprocedure('network_submit_order(text,jsonb,text,text,text,numeric)') IS NULL
     OR to_regprocedure('_pos_claim_op(text,text,text)') IS NULL OR to_regprocedure('_net_event(uuid,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'phase60 needs phase35, phase36 and phase56 first.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS network_order_delivery (
  order_id          uuid PRIMARY KEY REFERENCES network_orders(id),
  quote_id          uuid NOT NULL,
  buyer_tenant      uuid NOT NULL,
  supplier_tenant   uuid NOT NULL,
  snapshot          jsonb NOT NULL,                       -- the whole quote as it was when the order was placed (rates and places are in its private part)
  delivery_charged  numeric NOT NULL CHECK (delivery_charged >= 0),
  delivery_borne_by_supplier numeric NOT NULL DEFAULT 0 CHECK (delivery_borne_by_supplier >= 0),
  created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS network_order_delivery_quote_uq ON network_order_delivery (quote_id);   -- one quote, one order
ALTER TABLE network_orders ADD COLUMN IF NOT EXISTS delivery_quote_id uuid;
ALTER TABLE network_order_delivery ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON network_order_delivery FROM PUBLIC, anon, authenticated;

-- ============================================================ the one place the order rules live ============================================================
CREATE OR REPLACE FUNCTION _net_submit_order_core(
  p_client_reference text, p_lines jsonb, p_delivery_method text, p_delivery_address text, p_note text, p_expected_total numeric, p_quote_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_buyer uuid; v_prev jsonb; v_supplier uuid; v_n_off integer; v_n_sup integer; v_order uuid; v_ref text; v_buyer_name text; v_supplier_name text;
  r record; o network_offers; p record; pr network_price_quote; v_avail numeric; v_fee numeric := 0; v_sub numeric := 0; v_pending boolean := false;
  v_unit text; v_connected boolean; v_total numeric; v_today date := _net_today(); v_q network_delivery_quotes; v_qcharged numeric := 0;
BEGIN
  PERFORM pos_require('purchases.create');
  v_buyer := _net_me();
  IF p_delivery_method NOT IN ('DELIVERY','COLLECTION') THEN RAISE EXCEPTION 'Choose delivery or collection.' USING ERRCODE = '22023'; END IF;
  IF p_delivery_method = 'DELIVERY' AND coalesce(btrim(p_delivery_address), '') = '' THEN RAISE EXCEPTION 'Enter where the goods should be delivered.' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 OR jsonb_array_length(p_lines) > 50 THEN
    RAISE EXCEPTION 'An order needs between 1 and 50 lines.' USING ERRCODE = '22023';
  END IF;
  v_prev := _pos_claim_op('network_order', p_client_reference,
            md5(concat_ws('|', p_lines::text, p_delivery_method, coalesce(btrim(p_delivery_address), ''), coalesce(btrim(p_note), ''), coalesce(p_expected_total::text, ''), p_quote_id::text)));   -- concat_ws skips a NULL quote: the hash of an order without a quote is exactly what phase56 computed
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

  -- a delivery quote (phase59) turns "delivery" into a price the platform worked out. It is the buyer's own, still valid, for this supplier and exactly these lines, and used once.
  IF p_quote_id IS NOT NULL THEN
    SELECT * INTO v_q FROM network_delivery_quotes WHERE id = p_quote_id AND buyer_tenant = v_buyer FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'That delivery quote was not found. Ask for a new one.' USING ERRCODE = 'P0414'; END IF;
    IF v_q.expires_at <= now() THEN RAISE EXCEPTION 'The delivery quote has expired. Ask for a new one.' USING ERRCODE = 'P0414'; END IF;
    IF v_q.supplier_tenant <> v_supplier THEN RAISE EXCEPTION 'The delivery quote is for a different supplier. Ask for a new one.' USING ERRCODE = 'P0414'; END IF;
    IF EXISTS (SELECT 1 FROM network_order_delivery d WHERE d.quote_id = p_quote_id) THEN RAISE EXCEPTION 'That delivery quote was already used for an order. Ask for a new one.' USING ERRCODE = 'P0414'; END IF;
    IF (SELECT count(*) FROM jsonb_array_elements(v_q.snapshot -> 'lines')) <> (SELECT count(*) FROM _net_in)
       OR EXISTS (SELECT 1 FROM _net_in i WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_q.snapshot -> 'lines') z
                    WHERE (z ->> 'offer_id')::uuid = i.offer_id AND (z ->> 'quantity')::numeric = i.qty)) THEN
      RAISE EXCEPTION 'The items or quantities changed since the delivery quote. Ask for a new one.' USING ERRCODE = 'P0414';
    END IF;
    v_qcharged := (v_q.snapshot ->> 'delivery_charged')::numeric;
  END IF;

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
  IF p_quote_id IS NOT NULL THEN
    -- the quote fixed the delivery charge for these goods at THESE prices; if the goods now cost something else, the quote (free-delivery limit, landed total) no longer describes the order
    IF v_pending OR v_sub <> (v_q.snapshot ->> 'goods_total')::numeric THEN RAISE EXCEPTION 'Prices changed since the delivery quote. Ask for a new one.' USING ERRCODE = 'P0414'; END IF;
    v_fee := v_qcharged;
  END IF;
  v_total := CASE WHEN v_pending THEN NULL ELSE v_sub + v_fee END;
  IF p_expected_total IS NOT NULL AND v_total IS NOT NULL AND abs(p_expected_total - v_total) > 0.005 THEN
    RAISE EXCEPTION 'The price has changed. Please check the new total.' USING ERRCODE = 'P0410', DETAIL = v_total::text;   -- rolls back the order AND the claim
  END IF;
  UPDATE network_orders SET subtotal = CASE WHEN v_pending THEN NULL ELSE v_sub END, delivery_fee = v_fee, total = v_total, price_pending = v_pending WHERE id = v_order;
  IF p_quote_id IS NOT NULL THEN
    UPDATE network_orders SET delivery_quote_id = p_quote_id WHERE id = v_order;
    INSERT INTO network_order_delivery (order_id, quote_id, buyer_tenant, supplier_tenant, snapshot, delivery_charged, delivery_borne_by_supplier)
    VALUES (v_order, p_quote_id, v_buyer, v_supplier, v_q.snapshot, v_qcharged, coalesce((v_q.snapshot #>> '{private,delivery_borne_by_supplier}')::numeric, 0));
  END IF;
  PERFORM _net_event(v_order, v_buyer, 'SUBMITTED', jsonb_build_object('order_ref', v_ref, 'lines', v_n_off, 'total', v_total) || CASE WHEN p_quote_id IS NOT NULL THEN jsonb_build_object('delivery_quote_id', p_quote_id) ELSE '{}'::jsonb END);
  RETURN _pos_finish_op(p_client_reference, jsonb_build_object('order_id', v_order, 'order_ref', v_ref, 'status', 'AWAITING_CONFIRMATION', 'total', v_total, 'price_pending', v_pending)
    || CASE WHEN p_quote_id IS NOT NULL THEN jsonb_build_object('delivery_quote_id', p_quote_id, 'delivery_charged', v_qcharged) ELSE '{}'::jsonb END);
END $$;

-- the 6-argument function is now a thin door to the core: same signature, same behaviour, no quote
CREATE OR REPLACE FUNCTION network_submit_order(
  p_client_reference text, p_lines jsonb, p_delivery_method text, p_delivery_address text, p_note text, p_expected_total numeric DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RETURN _net_submit_order_core(p_client_reference, p_lines, p_delivery_method, p_delivery_address, p_note, p_expected_total, NULL);
END $$;

-- a delivery order with a delivery quote (always DELIVERY: a quote exists only for delivery). The address words are the buyer's own and go only on the order.
CREATE OR REPLACE FUNCTION network_submit_order_quoted(
  p_client_reference text, p_lines jsonb, p_delivery_quote_id uuid, p_delivery_address text, p_note text, p_expected_total numeric DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_delivery_quote_id IS NULL THEN RAISE EXCEPTION 'Choose a delivery quote, or use the ordinary order.' USING ERRCODE = '22023'; END IF;
  RETURN _net_submit_order_core(p_client_reference, p_lines, 'DELIVERY', p_delivery_address, p_note, p_expected_total, p_delivery_quote_id);
END $$;

-- how delivery was priced on an order: each side sees its own view
CREATE OR REPLACE FUNCTION network_order_delivery_view(p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; d network_order_delivery; s jsonb;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.view', 'sales.view');
  v_me := _net_me();
  SELECT * INTO d FROM network_order_delivery WHERE order_id = p_order_id AND (buyer_tenant = v_me OR supplier_tenant = v_me);
  IF NOT FOUND THEN RAISE EXCEPTION 'No delivery details for this order.' USING ERRCODE = '42501'; END IF;
  s := d.snapshot;
  IF d.buyer_tenant = v_me THEN
    RETURN (s - 'private') || jsonb_build_object('ok', true, 'role', 'BUYER');
  END IF;
  RETURN jsonb_build_object('ok', true, 'role', 'SUPPLIER', 'vehicle', s -> 'vehicle', 'load', s -> 'load', 'distance', jsonb_build_object('km', s #> '{distance,km}'),
    'delivery_charged', d.delivery_charged, 'delivery_borne_by_supplier', d.delivery_borne_by_supplier, 'goods_total', s -> 'goods_total',
    'dest_county', s #> '{private,dest_county}', 'dest_town', s #> '{private,dest_town}');
END $$;

DO $$ DECLARE f text; BEGIN
  REVOKE ALL ON FUNCTION _net_submit_order_core(text,jsonb,text,text,text,numeric,uuid) FROM PUBLIC, anon, authenticated;
  FOREACH f IN ARRAY ARRAY['network_submit_order(text,jsonb,text,text,text,numeric)', 'network_submit_order_quoted(text,jsonb,uuid,text,text,numeric)', 'network_order_delivery_view(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
