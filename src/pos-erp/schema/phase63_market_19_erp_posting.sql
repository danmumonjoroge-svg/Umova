-- 0019: Umova Market orders become real My Business sales (sale, items, payment, stock), with returns and reversals.
-- BACK UP FIRST. Run once, in the Supabase SQL editor. Safe to run twice. It never changes or deletes existing sales, stock or payments.
--
-- When a Market order becomes a sale:
--   * CASH / pay on delivery  -> when the order is COMPLETED (the shopper confirms receipt).
--   * M-PESA or any other     -> when that payment is recorded against that specific order (typed M-Pesa code, or a received
--                                till/paybill payment matched to it). Nothing is posted for money that has not arrived.
--   * Part-paid order         -> posts at completion, the unpaid rest as cash.
-- Posting writes lb_sales (COMPLETED) + lb_sale_items + lb_payments, takes stock out of the default warehouse the same way the till does
-- (lb_inventory + lb_stock_movements, type SALE), and marks the order's stock reservation as posted so it is not counted twice.
-- Reversals reuse the engine's own _reverse_sale_core; a part-return writes lb_refunds / lb_refund_items and puts the stock back.
-- Nothing here pays money out: a refund is only a to-do ("REFUND DUE") until the seller records that it was sent.
--
-- Not covered (be aware): the delivery fee is the seller's own flat fee and is not part of the sale; a Market sale carries no cashier shift,
-- so it is in sales and payment reports but not inside a cashier's shift cash-up; STK push from Market is not built (the shopper pays by till/paybill or cash).

DO $$ DECLARE m text; BEGIN
  FOREACH m IN ARRAY ARRAY['market_orders','market_order_lines','market_reservations','lb_sales','lb_sale_items','lb_payments','lb_refunds','lb_refund_items','lb_warehouses','lb_inventory','lb_stock_movements','lb_products','lb_mpesa_c2b_payments','lb_mpesa_c2b_allocations','lb_receipts'] LOOP
    IF to_regclass('public.' || m) IS NULL THEN RAISE EXCEPTION 'Cannot apply 0019: table % is missing. Nothing was changed.', m; END IF;
  END LOOP;
  FOREACH m IN ARRAY ARRAY['lb_products.cost_price','lb_products.reorder_level','lb_products.track_inventory','lb_inventory.stock_status','lb_inventory.warehouse_id','lb_receipts.receipt_data','lb_receipts.receipt_number','lb_receipts.receipt_type','lb_sales.client_reference','lb_mpesa_c2b_payments.bill_ref_number','lb_mpesa_c2b_payments.amount_used'] LOOP
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = split_part(m, '.', 1) AND column_name = split_part(m, '.', 2)) THEN
      RAISE EXCEPTION 'Cannot apply 0019: column % is missing. Nothing was changed.', m; END IF;
  END LOOP;
  IF to_regprocedure('public.generate_sale_number()') IS NULL THEN RAISE EXCEPTION 'Cannot apply 0019: generate_sale_number() is missing. Nothing was changed.'; END IF;
  IF to_regprocedure('public._reverse_sale_core(uuid,uuid,text,uuid,boolean)') IS NULL OR to_regprocedure('public._sale_reversal_stock_in(uuid,uuid,uuid,uuid,numeric,numeric,uuid,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'Cannot apply 0019: the sale reversal functions are missing. Nothing was changed.'; END IF;
  IF to_regprocedure('public._mkt_seller()') IS NULL OR to_regprocedure('public._mkt_event(uuid,text,text,jsonb)') IS NULL THEN RAISE EXCEPTION 'Cannot apply 0019: apply 0001-0018 first. Nothing was changed.'; END IF;
END $$;

-- ====================================================================== tables (locked: only the functions below touch them)
CREATE TABLE IF NOT EXISTS market_order_sales (
  order_id   uuid PRIMARY KEY REFERENCES market_orders(id),
  tenant_id  uuid NOT NULL,
  sale_id    uuid,
  status     text NOT NULL CHECK (status IN ('POSTED','FAILED','REVERSED')),
  error      text,
  warnings   jsonb NOT NULL DEFAULT '[]'::jsonb,
  attempts   integer NOT NULL DEFAULT 1,
  posted_at  timestamptz, updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS market_order_sale_lines (       -- which sale line came from which order line, and how much of it came back
  order_line_id uuid PRIMARY KEY REFERENCES market_order_lines(id),
  order_id      uuid NOT NULL REFERENCES market_orders(id),
  sale_item_id  uuid NOT NULL,
  returned_qty  numeric NOT NULL DEFAULT 0 CHECK (returned_qty >= 0)
);
CREATE TABLE IF NOT EXISTS market_order_payments (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id     uuid NOT NULL REFERENCES market_orders(id),
  tenant_id    uuid NOT NULL,
  method       text NOT NULL CHECK (method IN ('CASH','MOBILE_MONEY','CARD','BANK','OTHER')),
  amount       numeric NOT NULL CHECK (amount > 0),
  reference_no text,
  ref_norm     text,
  source       text NOT NULL CHECK (source IN ('MANUAL','MPESA_C2B')),
  c2b_id       uuid,
  recorded_by  uuid,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS market_order_payments_ref_uq ON market_order_payments (tenant_id, ref_norm) WHERE ref_norm IS NOT NULL;
CREATE INDEX IF NOT EXISTS market_order_payments_order_idx ON market_order_payments (order_id);
CREATE TABLE IF NOT EXISTS market_order_refunds (           -- money the seller owes back. A to-do until it is confirmed sent.
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id   uuid NOT NULL REFERENCES market_orders(id),
  tenant_id  uuid NOT NULL,
  refund_id  uuid,                                           -- lb_refunds row for a part-return
  kind       text NOT NULL CHECK (kind IN ('CANCELLED','RETURN','REVERSAL')),
  amount     numeric NOT NULL CHECK (amount > 0),
  method     text NOT NULL,
  reason     text,
  status     text NOT NULL DEFAULT 'DUE' CHECK (status IN ('DUE','PAID')),
  paid_reference text, paid_at timestamptz, paid_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS market_order_refunds_order_idx ON market_order_refunds (order_id);
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['market_order_sales','market_order_sale_lines','market_order_payments','market_order_refunds'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;

-- ====================================================================== helpers
CREATE OR REPLACE FUNCTION _mkt_norm_code(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT nullif(upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g')), '') $$;

-- amount the seller must receive for the goods (the delivery fee is the seller's own and is not part of the sale)
CREATE OR REPLACE FUNCTION _mkt_due(p_order uuid) RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT goods_total FROM market_orders WHERE id = p_order $$;
CREATE OR REPLACE FUNCTION _mkt_paid(p_order uuid) RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(sum(amount), 0) FROM market_order_payments WHERE order_id = p_order $$;

-- take stock out exactly the way the till does (applyStockMovement): lb_inventory row + a SALE movement. Untracked products are skipped.
CREATE OR REPLACE FUNCTION _mkt_stock_out(p_tenant uuid, p_business uuid, p_wh uuid, p_product uuid, p_qty numeric, p_cost numeric, p_sale uuid, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_track boolean; v_reorder numeric; v_inv lb_inventory%ROWTYPE; v_new numeric; v_status text;
BEGIN
  SELECT track_inventory, coalesce(reorder_level, 0) INTO v_track, v_reorder FROM lb_products WHERE id = p_product;
  IF NOT coalesce(v_track, false) THEN RETURN; END IF;
  SELECT * INTO v_inv FROM lb_inventory WHERE product_id = p_product AND warehouse_id = p_wh FOR UPDATE;
  v_new := coalesce(v_inv.quantity, 0) - p_qty;
  v_status := CASE WHEN v_new <= 0 THEN 'OUT_OF_STOCK' WHEN v_new <= v_reorder THEN 'LOW_STOCK' ELSE 'NORMAL' END;
  IF v_inv.id IS NOT NULL THEN
    UPDATE lb_inventory SET quantity = v_new, last_movement_at = now(), stock_status = v_status, updated_at = now() WHERE id = v_inv.id;
  ELSE
    INSERT INTO lb_inventory (tenant_id, business_id, warehouse_id, product_id, quantity, average_cost, last_movement_at, stock_status)
    VALUES (p_tenant, p_business, p_wh, p_product, v_new, coalesce(p_cost, 0), now(), v_status);
  END IF;
  INSERT INTO lb_stock_movements (tenant_id, business_id, warehouse_id, product_id, movement_type, reference_type, reference_id, quantity, unit_cost, total_cost, notes)
  VALUES (p_tenant, p_business, p_wh, p_product, 'SALE', 'SALE', p_sale, -p_qty, coalesce(p_cost, 0), p_qty * coalesce(p_cost, 0), p_note);
END $$;

-- ====================================================================== posting
-- Returns 'POSTED' (now or earlier), 'WAITING' (not payable yet), 'SKIPPED' (cancelled) or 'FAILED' (kept in the to-do list with the reason).
CREATE OR REPLACE FUNCTION _mkt_try_post(p_order uuid, p_at_completion boolean) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o market_orders%ROWTYPE; lnk market_order_sales%ROWTYPE; v_paid numeric; v_due numeric; v_wh uuid; v_biz uuid; v_sale uuid; v_num text; l record; p record;
        v_item uuid; v_cash numeric := 0; v_receipt jsonb; v_warn jsonb := '[]'::jsonb; v_items jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order FOR UPDATE;
  IF NOT FOUND THEN RETURN 'SKIPPED'; END IF;
  IF o.status IN ('CANCELLED','REJECTED') THEN RETURN 'SKIPPED'; END IF;
  SELECT * INTO lnk FROM market_order_sales WHERE order_id = p_order FOR UPDATE;
  IF FOUND AND lnk.status IN ('POSTED','REVERSED') THEN RETURN 'POSTED'; END IF;

  v_due := o.goods_total; v_paid := _mkt_paid(p_order);
  IF v_paid < v_due AND NOT p_at_completion THEN RETURN 'WAITING'; END IF;
  v_cash := greatest(v_due - v_paid, 0);

  BEGIN   -- everything below is one unit: if anything fails, nothing of it is kept and the reason is recorded
    SELECT id, business_id INTO v_wh, v_biz FROM lb_warehouses WHERE tenant_id = o.seller_tenant AND is_default = true ORDER BY created_at LIMIT 1;
    IF v_wh IS NULL THEN RAISE EXCEPTION 'This business has no default warehouse, so stock cannot be taken out.'; END IF;
    PERFORM set_config('pos.c2b_apply', 'on', true);      -- our own payment rows must not be treated as a cashier typing a received M-Pesa code (same switch the engine uses)
    INSERT INTO lb_sales (tenant_id, business_id, sale_number, status, subtotal, discount_total, tax_total, total_amount, notes, completed_at, client_reference)
    VALUES (o.seller_tenant, v_biz, generate_sale_number(), 'COMPLETED', v_due, 0, 0, v_due, 'Umova Market order ' || o.order_ref, now(), 'MKT-' || o.order_ref)
    RETURNING id, sale_number INTO v_sale, v_num;
    FOR l IN SELECT * FROM market_order_lines WHERE order_id = p_order ORDER BY id LOOP
      INSERT INTO lb_sale_items (tenant_id, sale_id, product_id, quantity, unit_price, cost_price, discount_amount, discount_percent, tax_amount, total_price, selling_mode)
      VALUES (o.seller_tenant, v_sale, l.product_id, l.qty, l.unit_price, coalesce((SELECT cost_price FROM lb_products WHERE id = l.product_id), 0), 0, 0, 0, l.line_total, 'PER_UNIT')
      RETURNING id INTO v_item;
      INSERT INTO market_order_sale_lines (order_line_id, order_id, sale_item_id) VALUES (l.id, p_order, v_item) ON CONFLICT (order_line_id) DO NOTHING;
      PERFORM _mkt_stock_out(o.seller_tenant, v_biz, v_wh, l.product_id, l.qty, coalesce((SELECT cost_price FROM lb_products WHERE id = l.product_id), 0), v_sale, 'Umova Market order ' || o.order_ref);
      IF EXISTS (SELECT 1 FROM lb_inventory i JOIN lb_products pr ON pr.id = i.product_id WHERE i.product_id = l.product_id AND i.warehouse_id = v_wh AND i.quantity < 0 AND pr.track_inventory) THEN
        v_warn := v_warn || to_jsonb(('STOCK_NEGATIVE: "' || l.title || '" is now below zero in your stock. Check the count.')::text); END IF;
      v_items := v_items || jsonb_build_object('product_id', l.product_id, 'name', l.title, 'quantity', l.qty, 'unit_price', l.unit_price, 'total_price', l.line_total);
    END LOOP;
    -- typed-in payments go in as they are. Received till/paybill payments are grouped per M-Pesa transaction (one transaction can be used in two parts);
    -- if only part of a transaction went to this order, its reference carries the order so the engine's "one M-Pesa code, one payment" rule is not broken.
    FOR p IN SELECT method, amount, reference_no, min(created_at) AS at FROM (
               SELECT method, amount, reference_no, created_at FROM market_order_payments WHERE order_id = p_order AND source = 'MANUAL'
               UNION ALL
               SELECT 'MOBILE_MONEY', sum(mp.amount), CASE WHEN sum(mp.amount) = max(c.amount) THEN max(c.trans_id) ELSE max(c.trans_id) || '/' || o.order_ref END, min(mp.created_at)
                 FROM market_order_payments mp JOIN lb_mpesa_c2b_payments c ON c.id = mp.c2b_id WHERE mp.order_id = p_order AND mp.source = 'MPESA_C2B' GROUP BY mp.c2b_id) q
             GROUP BY method, amount, reference_no, created_at ORDER BY min(created_at) LOOP
      INSERT INTO lb_payments (tenant_id, business_id, sale_id, payment_method, amount, change_amount, reference_no, status)
      VALUES (o.seller_tenant, v_biz, v_sale, p.method::lb_payment_method, p.amount, 0, p.reference_no, 'COMPLETED');
    END LOOP;
    IF v_cash > 0 THEN
      INSERT INTO lb_payments (tenant_id, business_id, sale_id, payment_method, amount, change_amount, reference_no, status)
      VALUES (o.seller_tenant, v_biz, v_sale, 'CASH', v_cash, 0, NULL, 'COMPLETED');
    END IF;
    -- the goods have left the shelf: the reservation stops counting and the stock count carries the change
    UPDATE market_reservations SET status = 'CONSUMED', erp_posted = true WHERE status IN ('ACTIVE','CONSUMED') AND order_line_id IN (SELECT id FROM market_order_lines WHERE order_id = p_order);
    BEGIN
      v_receipt := jsonb_build_object('sale_number', v_num, 'items', v_items, 'subtotal', v_due, 'discount_total', 0, 'tax_total', 0, 'total_amount', v_due, 'completed_at', now(), 'source', 'Umova Market ' || o.order_ref);
      INSERT INTO lb_receipts (tenant_id, business_id, sale_id, receipt_number, receipt_type, receipt_data)
      VALUES (o.seller_tenant, v_biz, v_sale, 'RCPT-' || to_char(now(), 'YYYYMMDD') || '-' || substr(v_sale::text, 1, 8), 'THERMAL', v_receipt);
    EXCEPTION WHEN OTHERS THEN v_warn := v_warn || to_jsonb('RECEIPT_NOT_SAVED: the sale was saved but its receipt record was not (' || SQLERRM || ').'::text);
    END;
    INSERT INTO market_order_sales (order_id, tenant_id, sale_id, status, error, warnings, attempts, posted_at)
    VALUES (p_order, o.seller_tenant, v_sale, 'POSTED', NULL, v_warn, 1, now())
    ON CONFLICT (order_id) DO UPDATE SET sale_id = EXCLUDED.sale_id, status = 'POSTED', error = NULL, warnings = EXCLUDED.warnings, posted_at = now(), updated_at = now(), attempts = market_order_sales.attempts + 1;
    PERFORM _mkt_event(p_order, 'SYSTEM', 'POSTED_TO_SALES', jsonb_build_object('sale_number', v_num, 'paid', v_paid, 'cash', v_cash));
    RETURN 'POSTED';
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO market_order_sales (order_id, tenant_id, status, error) VALUES (p_order, o.seller_tenant, 'FAILED', left(SQLERRM, 400))
    ON CONFLICT (order_id) DO UPDATE SET status = 'FAILED', error = left(SQLERRM, 400), attempts = market_order_sales.attempts + 1, updated_at = now();
    RETURN 'FAILED';
  END;
END $$;

-- cancelled / rejected after money or a sale exists: undo the sale (engine's own reversal) and list the money to send back
CREATE OR REPLACE FUNCTION _mkt_unwind(p_order uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o market_orders%ROWTYPE; lnk market_order_sales%ROWTYPE; v_res jsonb; v_paid numeric; v_method text; v_ret numeric;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order;
  SELECT * INTO lnk FROM market_order_sales WHERE order_id = p_order FOR UPDATE;
  v_paid := _mkt_paid(p_order);
  SELECT method INTO v_method FROM market_order_payments WHERE order_id = p_order GROUP BY method ORDER BY sum(amount) DESC LIMIT 1;
  IF FOUND AND lnk.status = 'POSTED' THEN
    BEGIN
      v_res := _reverse_sale_core(lnk.sale_id, o.seller_tenant, 'Umova Market order ' || o.order_ref || ' ' || lower(o.status), NULL, false);
      UPDATE market_order_sales SET status = 'REVERSED', warnings = coalesce(v_res -> 'warnings', '[]'::jsonb), updated_at = now() WHERE order_id = p_order;
    EXCEPTION WHEN OTHERS THEN
      UPDATE market_order_sales SET status = 'FAILED', error = 'Could not reverse the sale: ' || left(SQLERRM, 300), updated_at = now() WHERE order_id = p_order;
      RETURN;
    END;
  ELSIF FOUND AND lnk.status = 'FAILED' THEN
    NULL;   -- never became a sale, so there is nothing to reverse
  END IF;
  -- money already received (paid before the order was cancelled): the seller owes it back, less what was already returned
  SELECT coalesce(sum(amount), 0) INTO v_ret FROM market_order_refunds WHERE order_id = p_order;
  IF v_paid - v_ret > 0 THEN
    INSERT INTO market_order_refunds (order_id, tenant_id, kind, amount, method, reason) VALUES (p_order, o.seller_tenant, 'CANCELLED', v_paid - v_ret, coalesce(v_method, 'MOBILE_MONEY'), 'Order ' || lower(o.status));
  END IF;
  PERFORM _mkt_event(p_order, 'SYSTEM', 'MONEY_UNWOUND', jsonb_build_object('paid', v_paid, 'reversed', lnk.status = 'POSTED'));
END $$;

CREATE OR REPLACE FUNCTION _mkt_orders_posting_trg() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.status = 'COMPLETED' AND OLD.status IS DISTINCT FROM 'COMPLETED' THEN PERFORM _mkt_try_post(NEW.id, true);
  ELSIF NEW.status IN ('CANCELLED','REJECTED') AND OLD.status NOT IN ('CANCELLED','REJECTED') THEN PERFORM _mkt_unwind(NEW.id);
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_market_orders_posting ON market_orders;
CREATE TRIGGER trg_market_orders_posting AFTER UPDATE OF status ON market_orders FOR EACH ROW EXECUTE FUNCTION _mkt_orders_posting_trg();

-- ====================================================================== seller actions
-- record a payment against an order (typed M-Pesa code, cash, card, bank...)
CREATE OR REPLACE FUNCTION market_record_order_payment(p_order_id uuid, p_method text, p_amount numeric, p_reference text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders%ROWTYPE; v_code text; v_left numeric; v_res text;
BEGIN
  PERFORM pos_require('payments.record'); v_me := _mkt_seller();
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF p_method NOT IN ('CASH','MOBILE_MONEY','CARD','BANK','OTHER') THEN RAISE EXCEPTION 'Choose how it was paid.' USING ERRCODE = '22023'; END IF;
  IF o.status IN ('CANCELLED','REJECTED') THEN RAISE EXCEPTION 'This order is %. No payment can be recorded on it.', lower(o.status) USING ERRCODE = 'P0413'; END IF;
  IF EXISTS (SELECT 1 FROM market_order_sales WHERE order_id = o.id AND status IN ('POSTED','REVERSED')) THEN RAISE EXCEPTION 'This order is already recorded as a sale.' USING ERRCODE = 'P0413'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Enter the amount received.' USING ERRCODE = '22023'; END IF;
  v_left := o.goods_total - _mkt_paid(o.id);
  IF p_amount > v_left + 0.004 THEN RAISE EXCEPTION 'KES % is more than is still owed on this order (KES %).', p_amount, v_left USING ERRCODE = '22023'; END IF;
  IF p_method = 'MOBILE_MONEY' THEN
    v_code := _mkt_norm_code(p_reference);
    IF v_code IS NULL OR length(v_code) < 8 THEN RAISE EXCEPTION 'Enter the M-Pesa code from the message (for example QGH7XK2LM9).' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM lb_payments WHERE tenant_id = v_me AND payment_method = 'MOBILE_MONEY' AND _mkt_norm_code(reference_no) = v_code)
       OR EXISTS (SELECT 1 FROM market_order_payments WHERE tenant_id = v_me AND ref_norm = v_code) THEN
      RAISE EXCEPTION 'That M-Pesa code is already recorded. A payment can only be counted once.' USING ERRCODE = 'P0409'; END IF;
    IF EXISTS (SELECT 1 FROM lb_mpesa_c2b_payments WHERE tenant_id = v_me AND _mkt_norm_code(trans_id) = v_code) THEN
      RAISE EXCEPTION 'That code is in your received M-Pesa list. Use "Match a received payment" so it is not counted twice.' USING ERRCODE = 'P0409'; END IF;
  ELSIF p_method <> 'CASH' AND coalesce(btrim(p_reference), '') = '' THEN RAISE EXCEPTION 'Enter a reference for this payment.' USING ERRCODE = '22023';
  END IF;
  INSERT INTO market_order_payments (order_id, tenant_id, method, amount, reference_no, ref_norm, source, recorded_by)
  VALUES (o.id, v_me, p_method, p_amount, coalesce(v_code, nullif(btrim(p_reference), '')), v_code, 'MANUAL', auth.uid());   -- an M-Pesa code is stored in its clean form
  PERFORM _mkt_event(o.id, 'SELLER', 'PAYMENT_RECORDED', jsonb_build_object('method', p_method, 'amount', p_amount));
  v_res := _mkt_try_post(o.id, false);
  RETURN jsonb_build_object('ok', true, 'posting', v_res, 'paid', _mkt_paid(o.id), 'due', o.goods_total);
END $$;

-- received till/paybill payments that look like they belong to this order (same reference, or same amount from the shopper's phone)
CREATE OR REPLACE FUNCTION market_suggest_c2b(p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders%ROWTYPE; v_left numeric; v_ph text;
BEGIN
  PERFORM pos_require('payments.record'); v_me := _mkt_seller();
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  v_left := o.goods_total - _mkt_paid(o.id); v_ph := right(regexp_replace(o.buyer_phone, '[^0-9]', '', 'g'), 9);
  RETURN jsonb_build_object('items', coalesce((SELECT jsonb_agg(x ORDER BY (x ->> 'exact_ref') DESC, x ->> 'time' DESC) FROM (
    SELECT jsonb_build_object('c2b_id', c.id, 'trans_id', c.trans_id, 'amount', c.amount - c.amount_used, 'payer', c.payer_name, 'time', c.trans_time,
             'exact_ref', (_mkt_norm_code(c.bill_ref_number) = _mkt_norm_code(o.order_ref))::text) AS x
      FROM lb_mpesa_c2b_payments c
     WHERE c.tenant_id = v_me AND c.status IN ('NEW','PARTLY_USED') AND c.amount - c.amount_used > 0
       AND (_mkt_norm_code(c.bill_ref_number) = _mkt_norm_code(o.order_ref) OR (v_ph <> '' AND right(regexp_replace(coalesce(c.msisdn, ''), '[^0-9]', '', 'g'), 9) = v_ph AND c.amount - c.amount_used = v_left))
     ORDER BY c.trans_time DESC LIMIT 10) s), '[]'::jsonb));
END $$;

-- use a received M-Pesa payment on this order
CREATE OR REPLACE FUNCTION market_match_c2b(p_order_id uuid, p_c2b_id uuid, p_amount numeric DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders%ROWTYPE; c lb_mpesa_c2b_payments%ROWTYPE; v_left numeric; v_owed numeric; v_amt numeric; v_res text;
BEGIN
  PERFORM pos_require('payments.record'); v_me := _mkt_seller();
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF o.status IN ('CANCELLED','REJECTED') THEN RAISE EXCEPTION 'This order is %.', lower(o.status) USING ERRCODE = 'P0413'; END IF;
  IF EXISTS (SELECT 1 FROM market_order_sales WHERE order_id = o.id AND status IN ('POSTED','REVERSED')) THEN RAISE EXCEPTION 'This order is already recorded as a sale.' USING ERRCODE = 'P0413'; END IF;
  SELECT * INTO c FROM lb_mpesa_c2b_payments WHERE id = p_c2b_id AND tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found.' USING ERRCODE = '42501'; END IF;
  IF c.status NOT IN ('NEW','PARTLY_USED') THEN RAISE EXCEPTION 'This M-Pesa payment (%) is already %: it cannot be used again.', c.trans_id, lower(replace(c.status, '_', ' ')) USING ERRCODE = 'P0409'; END IF;
  v_left := c.amount - c.amount_used; v_owed := o.goods_total - _mkt_paid(o.id);
  IF v_left <= 0 THEN RAISE EXCEPTION 'This M-Pesa payment has nothing left to use.' USING ERRCODE = 'P0409'; END IF;
  IF v_owed <= 0 THEN RAISE EXCEPTION 'This order is already fully paid.' USING ERRCODE = 'P0409'; END IF;
  v_amt := coalesce(p_amount, least(v_left, v_owed));
  IF v_amt <= 0 OR v_amt > v_left + 0.004 OR v_amt > v_owed + 0.004 THEN RAISE EXCEPTION 'You can use at most KES % here (payment has KES % left, order owes KES %).', least(v_left, v_owed), v_left, v_owed USING ERRCODE = '22023'; END IF;
  PERFORM set_config('pos.c2b_apply', 'on', true);
  INSERT INTO market_order_payments (order_id, tenant_id, method, amount, reference_no, ref_norm, source, c2b_id, recorded_by)
  VALUES (o.id, v_me, 'MOBILE_MONEY', v_amt, c.trans_id, NULL, 'MPESA_C2B', c.id, auth.uid());   -- no ref_norm: one transaction may be used in parts; c2b status/amount_used guard it
  BEGIN   -- the engine's own history row; if its table refuses this kind of target the payment is still marked used below
    INSERT INTO lb_mpesa_c2b_allocations (tenant_id, business_id, c2b_id, target_type, target_id, amount, result, applied_by)
    VALUES (c.tenant_id, c.business_id, c.id, 'MARKET_ORDER', o.id, v_amt, jsonb_build_object('order_ref', o.order_ref), auth.uid());
  EXCEPTION WHEN check_violation OR invalid_text_representation THEN NULL;
  END;
  UPDATE lb_mpesa_c2b_payments SET amount_used = amount_used + v_amt, status = CASE WHEN amount_used + v_amt >= amount THEN 'USED' ELSE 'PARTLY_USED' END, updated_at = now() WHERE id = c.id;
  PERFORM _mkt_event(o.id, 'SELLER', 'PAYMENT_MATCHED', jsonb_build_object('amount', v_amt));
  v_res := _mkt_try_post(o.id, false);
  RETURN jsonb_build_object('ok', true, 'posting', v_res, 'applied', v_amt, 'paid', _mkt_paid(o.id), 'due', o.goods_total);
END $$;

-- try again after a failed posting (for example a missing default warehouse that has since been set up)
CREATE OR REPLACE FUNCTION market_retry_posting(p_order_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders%ROWTYPE; v_res text; v_err text;
BEGIN
  PERFORM pos_require('sales.create'); v_me := _mkt_seller();
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  v_res := _mkt_try_post(o.id, o.status = 'COMPLETED');
  SELECT error INTO v_err FROM market_order_sales WHERE order_id = o.id;
  RETURN jsonb_build_object('ok', v_res = 'POSTED', 'posting', v_res, 'error', v_err);
END $$;

-- return goods after the sale: p_lines = [{"order_line_id": "...", "qty": 1}]. Everything back at once reverses the sale; otherwise a part-return.
CREATE OR REPLACE FUNCTION market_order_return(p_order_id uuid, p_lines jsonb, p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders%ROWTYPE; lnk market_order_sales%ROWTYPE; s lb_sales%ROWTYPE; x jsonb; sl record; v_q numeric; v_amt numeric := 0; v_all boolean; v_wh uuid; v_ref uuid;
        v_method text; v_n integer; v_res jsonb; v_done boolean; v_rows jsonb := '[]'::jsonb;
BEGIN
  PERFORM pos_require('refunds.approve'); v_me := _mkt_seller();
  IF length(btrim(coalesce(p_reason, ''))) < 5 THEN RAISE EXCEPTION 'Give a reason of at least 5 characters.' USING ERRCODE = '22023'; END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) = 0 THEN RAISE EXCEPTION 'Choose what is being returned.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO lnk FROM market_order_sales WHERE order_id = o.id FOR UPDATE;
  IF NOT FOUND OR lnk.status <> 'POSTED' THEN RAISE EXCEPTION 'This order is not recorded as a sale, so there is nothing to return.' USING ERRCODE = 'P0413'; END IF;
  SELECT * INTO s FROM lb_sales WHERE id = lnk.sale_id FOR UPDATE;
  IF s.status::text NOT IN ('COMPLETED','PARTIALLY_REFUNDED') THEN RAISE EXCEPTION 'This sale is %.', lower(s.status::text) USING ERRCODE = 'P0413'; END IF;
  SELECT method INTO v_method FROM market_order_payments WHERE order_id = o.id GROUP BY method ORDER BY sum(amount) DESC LIMIT 1;
  v_method := coalesce(v_method, 'CASH');

  -- validate every line first; nothing is written until all are fine
  FOR x IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
    SELECT m.*, ol.unit_price, ol.qty AS sold, ol.title INTO sl FROM market_order_sale_lines m JOIN market_order_lines ol ON ol.id = m.order_line_id
     WHERE m.order_line_id = (x ->> 'order_line_id')::uuid AND m.order_id = o.id;
    IF sl.order_line_id IS NULL THEN RAISE EXCEPTION 'One of the items is not on this order.' USING ERRCODE = '22023'; END IF;
    v_q := (x ->> 'qty')::numeric;
    IF v_q IS NULL OR v_q <= 0 THEN RAISE EXCEPTION 'Each returned quantity must be above zero.' USING ERRCODE = '22023'; END IF;
    IF v_q > sl.sold - sl.returned_qty THEN RAISE EXCEPTION 'Only % of "%" can still be returned.', sl.sold - sl.returned_qty, sl.title USING ERRCODE = '22023'; END IF;
    v_amt := v_amt + v_q * sl.unit_price;
  END LOOP;
  IF (SELECT count(DISTINCT x2 ->> 'order_line_id') FROM jsonb_array_elements(p_lines) x2) <> jsonb_array_length(p_lines) THEN RAISE EXCEPTION 'List each item once.' USING ERRCODE = '22023'; END IF;

  v_all := NOT EXISTS (SELECT 1 FROM market_order_sale_lines m WHERE m.order_id = o.id AND m.returned_qty > 0)
       AND NOT EXISTS (SELECT 1 FROM market_order_lines ol WHERE ol.order_id = o.id AND ol.qty > coalesce((SELECT (e ->> 'qty')::numeric FROM jsonb_array_elements(p_lines) e WHERE (e ->> 'order_line_id')::uuid = ol.id), 0));
  IF v_all THEN
    v_res := _reverse_sale_core(lnk.sale_id, o.seller_tenant, 'Umova Market return · ' || btrim(p_reason), auth.uid(), false);
    UPDATE market_order_sales SET status = 'REVERSED', warnings = coalesce(v_res -> 'warnings', '[]'::jsonb), updated_at = now() WHERE order_id = o.id;
    UPDATE market_order_sale_lines SET returned_qty = (SELECT qty FROM market_order_lines WHERE id = order_line_id) WHERE order_id = o.id;
    INSERT INTO market_order_refunds (order_id, tenant_id, kind, amount, method, reason) VALUES (o.id, v_me, 'REVERSAL', v_amt, v_method, btrim(p_reason));
    PERFORM _mkt_event(o.id, 'SELLER', 'RETURNED_ALL', jsonb_build_object('amount', v_amt));
    RETURN jsonb_build_object('ok', true, 'kind', 'REVERSAL', 'refund_due', v_amt, 'method', v_method, 'warnings', coalesce(v_res -> 'warnings', '[]'::jsonb));
  END IF;

  SELECT id INTO v_wh FROM lb_warehouses WHERE tenant_id = o.seller_tenant AND is_default = true ORDER BY created_at LIMIT 1;
  IF v_wh IS NULL THEN RAISE EXCEPTION 'This business has no default warehouse, so returned stock cannot be put back.' USING ERRCODE = 'P0413'; END IF;
  SELECT count(*) + 1 INTO v_n FROM lb_refunds WHERE sale_id = s.id;
  v_done := NOT EXISTS (SELECT 1 FROM market_order_sale_lines m JOIN market_order_lines ol ON ol.id = m.order_line_id
                         WHERE m.order_id = o.id AND ol.qty > m.returned_qty + coalesce((SELECT (e ->> 'qty')::numeric FROM jsonb_array_elements(p_lines) e WHERE (e ->> 'order_line_id')::uuid = m.order_line_id), 0));
  INSERT INTO lb_refunds (tenant_id, business_id, sale_id, refund_number, refund_type, total_amount, reason, status)
  VALUES (o.seller_tenant, s.business_id, s.id, 'REF-' || s.sale_number || '-' || v_n, CASE WHEN v_done THEN 'FULL' ELSE 'PARTIAL' END::lb_refund_type, v_amt, btrim(p_reason), 'COMPLETED') RETURNING id INTO v_ref;
  FOR x IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
    SELECT m.sale_item_id, ol.unit_price, ol.product_id INTO sl FROM market_order_sale_lines m JOIN market_order_lines ol ON ol.id = m.order_line_id WHERE m.order_line_id = (x ->> 'order_line_id')::uuid;
    v_q := (x ->> 'qty')::numeric;
    INSERT INTO lb_refund_items (tenant_id, refund_id, sale_item_id, quantity, unit_price, refund_amount) VALUES (o.seller_tenant, v_ref, sl.sale_item_id, v_q, sl.unit_price, v_q * sl.unit_price);
    IF EXISTS (SELECT 1 FROM lb_products WHERE id = sl.product_id AND track_inventory) THEN
      PERFORM _sale_reversal_stock_in(o.seller_tenant, s.business_id, v_wh, sl.product_id, v_q, coalesce((SELECT cost_price FROM lb_sale_items WHERE id = sl.sale_item_id), 0), s.id, 'Umova Market return ' || o.order_ref || ' · ' || btrim(p_reason), auth.uid());
    END IF;
    UPDATE market_order_sale_lines SET returned_qty = returned_qty + v_q WHERE order_line_id = (x ->> 'order_line_id')::uuid;
  END LOOP;
  UPDATE lb_sales SET status = CASE WHEN v_done THEN 'REFUNDED' ELSE 'PARTIALLY_REFUNDED' END::lb_sale_status, updated_at = now() WHERE id = s.id;
  INSERT INTO market_order_refunds (order_id, tenant_id, refund_id, kind, amount, method, reason) VALUES (o.id, v_me, v_ref, 'RETURN', v_amt, v_method, btrim(p_reason));
  PERFORM _mkt_event(o.id, 'SELLER', 'RETURNED_PART', jsonb_build_object('amount', v_amt));
  RETURN jsonb_build_object('ok', true, 'kind', 'RETURN', 'refund_due', v_amt, 'method', v_method,
    'warnings', CASE WHEN v_method = 'MOBILE_MONEY' THEN jsonb_build_array('MPESA_PAYOUT: send KES ' || v_amt || ' back to the shopper by M-Pesa. The system cannot do this for you.')
                     WHEN v_method = 'CASH' THEN jsonb_build_array('CASH_REFUND: give the shopper KES ' || v_amt || ' cash back.') ELSE '[]'::jsonb END);
END $$;

-- the seller says the money has been sent back
CREATE OR REPLACE FUNCTION market_confirm_refund_paid(p_refund_row uuid, p_reference text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; r market_order_refunds%ROWTYPE;
BEGIN
  PERFORM pos_require('refunds.approve', 'payments.record'); v_me := _mkt_seller();
  SELECT * INTO r FROM market_order_refunds WHERE id = p_refund_row AND tenant_id = v_me FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund not found.' USING ERRCODE = '42501'; END IF;
  IF r.status = 'PAID' THEN RETURN jsonb_build_object('ok', true, 'duplicate', true); END IF;
  IF r.method = 'MOBILE_MONEY' AND length(coalesce(_mkt_norm_code(p_reference), '')) < 8 THEN RAISE EXCEPTION 'Enter the M-Pesa code of the money you sent back.' USING ERRCODE = '22023'; END IF;
  UPDATE market_order_refunds SET status = 'PAID', paid_reference = nullif(btrim(p_reference), ''), paid_at = now(), paid_by = auth.uid() WHERE id = r.id;
  PERFORM _mkt_event(r.order_id, 'SELLER', 'REFUND_PAID', jsonb_build_object('amount', r.amount));
  RETURN jsonb_build_object('ok', true, 'duplicate', false);
END $$;

-- what the seller sees for one order: money in, the sale it became, returns, and anything that needs attention
CREATE OR REPLACE FUNCTION market_order_money(p_order_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; o market_orders%ROWTYPE; lnk market_order_sales%ROWTYPE; v_num text;
BEGIN
  PERFORM pos_require('sales.view', 'sales.create', 'payments.record'); v_me := _mkt_seller();
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND seller_tenant = v_me;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO lnk FROM market_order_sales WHERE order_id = o.id;
  IF lnk.sale_id IS NOT NULL THEN SELECT sale_number INTO v_num FROM lb_sales WHERE id = lnk.sale_id; END IF;
  RETURN jsonb_build_object('due', o.goods_total, 'paid', _mkt_paid(o.id), 'posting', coalesce(lnk.status, 'NOT_POSTED'), 'error', lnk.error, 'warnings', coalesce(lnk.warnings, '[]'::jsonb), 'sale_number', v_num,
    'payments', coalesce((SELECT jsonb_agg(jsonb_build_object('method', method, 'amount', amount, 'reference', reference_no, 'source', source, 'at', created_at) ORDER BY created_at) FROM market_order_payments WHERE order_id = o.id), '[]'::jsonb),
    'refunds', coalesce((SELECT jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'amount', amount, 'method', method, 'status', status, 'reference', paid_reference, 'reason', reason) ORDER BY created_at) FROM market_order_refunds WHERE order_id = o.id), '[]'::jsonb),
    'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('order_line_id', ol.id, 'title', ol.title, 'sold', ol.qty, 'returned', coalesce(m.returned_qty, 0), 'unit_price', ol.unit_price) ORDER BY ol.id)
                         FROM market_order_lines ol LEFT JOIN market_order_sale_lines m ON m.order_line_id = ol.id WHERE ol.order_id = o.id), '[]'::jsonb));
END $$;

-- the seller's to-do list: sales that failed to post, and money still to send back
CREATE OR REPLACE FUNCTION market_money_todo() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid;
BEGIN
  PERFORM pos_require('sales.view', 'sales.create', 'payments.record'); v_me := _mkt_seller();
  RETURN jsonb_build_object(
    'failed', coalesce((SELECT jsonb_agg(jsonb_build_object('order_id', s.order_id, 'order_ref', o.order_ref, 'error', s.error) ORDER BY s.updated_at DESC) FROM market_order_sales s JOIN market_orders o ON o.id = s.order_id WHERE s.tenant_id = v_me AND s.status = 'FAILED'), '[]'::jsonb),
    'refunds_due', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'order_id', r.order_id, 'order_ref', o.order_ref, 'amount', r.amount, 'method', r.method, 'kind', r.kind, 'buyer_name', o.buyer_name, 'buyer_phone', o.buyer_phone) ORDER BY r.created_at) FROM market_order_refunds r JOIN market_orders o ON o.id = r.order_id WHERE r.tenant_id = v_me AND r.status = 'DUE'), '[]'::jsonb));
END $$;

-- ====================================================================== permissions: seller functions to signed-in users; internals to nobody
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['_mkt_norm_code(text)','_mkt_due(uuid)','_mkt_paid(uuid)','_mkt_stock_out(uuid,uuid,uuid,uuid,numeric,numeric,uuid,text)','_mkt_try_post(uuid,boolean)','_mkt_unwind(uuid)','_mkt_orders_posting_trg()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['market_record_order_payment(uuid,text,numeric,text)','market_suggest_c2b(uuid)','market_match_c2b(uuid,uuid,numeric)','market_retry_posting(uuid)','market_order_return(uuid,jsonb,text)','market_confirm_refund_paid(uuid,text)','market_order_money(uuid)','market_money_todo()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
