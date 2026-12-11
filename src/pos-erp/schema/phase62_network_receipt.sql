-- phase62_network_receipt.sql   (Umova Supply Chain Network, Phase 7: buyer receipt, delivered trips, dispute replies and resolution)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read "BEFORE YOU RUN" first.
-- Blueprint: NETWORK_EXPANSION_PHASE1_AUDIT.md, 6.3 to 6.9 (statuses, partial receiving, disputes).
--
-- WHY: phase36 added the column network_order_lines.qty_received and the statuses PARTIALLY_RECEIVED and RECEIVED, but NO function ever sets
--   them. Until now an order stayed DISPATCHED for ever and a dispute could be raised but never answered or closed. This file adds that.
--
-- WHAT IT DOES
--   * network_receive_order: the BUYER records what arrived, per line (or "everything not yet received"). Only up to what was sent and not
--     yet received. Optionally names the trip it came on: that trip becomes DELIVERED (new last step, buyer only).
--     Status afterwards: RECEIVED when everything confirmed was sent and received; DISPATCHED when everything sent so far is received but the
--     supplier still has more to send (they can use "send more"); PARTIALLY_RECEIVED when some of what was sent is still outstanding.
--     Safe to retry (phase35 ledger).
--   * network_dispute_say: either side adds a short message while the order is DISPUTED (up to 30 per dispute).
--   * network_dispute_resolve: the BUYER closes the dispute with a note; the order goes back to the status its quantities say (rule above).
--   * network_order_dispute: both sides read the reason, the messages and whether it is open.
--   * network_shipments.status gains DELIVERED. The supplier cannot set it and cannot move a delivered trip (phase61 function refuses it).
--   * 1 new locked table (append-only), 5 new functions (1 internal). network_dispute_order, network_dispatch_order, network_get_order are NOT changed.
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * It does NOT post stock, a purchase record, an invoice or a payment on either side (that is the later ERP-integration phase). It only records quantities.
--   * No proof of delivery by code, photo or signature. The buyer's word is the proof. Owner to decide if a delivery code is wanted.
--   * Only the buyer closes a dispute. There is no platform mediation, no refund, no credit note, no evidence upload.
--   * A buyer cannot receive while the order is DISPUTED (resolve first). While PARTIALLY_RECEIVED the supplier cannot "send more" (phase36 rule) until the buyer
--     receives the rest or the order is resolved.
--
-- BEFORE YOU RUN: phase35, phase36 and phase61 must be applied. Re-running this file is safe.
-- ROLLBACK: DROP FUNCTION network_receive_order(uuid,text,jsonb,text,uuid); DROP FUNCTION network_dispute_say(uuid,text,text); DROP FUNCTION network_dispute_resolve(uuid,text,text);
--   DROP FUNCTION network_order_dispute(uuid); DROP FUNCTION _net_receipt_status(uuid); DROP TABLE network_dispute_messages;
--   (To drop DELIVERED from the trip statuses first move any DELIVERED trip back to OUT_FOR_DELIVERY, then re-add the phase61 check.) Quantities already received stay on the orders.

DO $$ BEGIN
  IF to_regclass('public.network_orders') IS NULL OR to_regclass('public.network_shipments') IS NULL OR to_regprocedure('_net_order_for_update(uuid,text)') IS NULL
     OR to_regprocedure('_pos_claim_op(text,text,text)') IS NULL OR to_regprocedure('_net_ship_event(uuid,uuid,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'phase62 needs phase35, phase36 and phase61. Apply them first.';
  END IF;
END $$;

-- DELIVERED joins the trip statuses (same constraint name phase61 got from Postgres)
ALTER TABLE network_shipments DROP CONSTRAINT IF EXISTS network_shipments_status_check;
ALTER TABLE network_shipments ADD CONSTRAINT network_shipments_status_check CHECK (status IN ('DISPATCHED','IN_TRANSIT','ARRIVED','OUT_FOR_DELIVERY','DELIVERED'));

CREATE TABLE IF NOT EXISTS network_dispute_messages (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id     uuid NOT NULL REFERENCES network_orders(id),
  actor_tenant uuid NOT NULL,
  actor_staff  uuid,
  side         text NOT NULL CHECK (side IN ('BUYER','SUPPLIER')),
  kind         text NOT NULL DEFAULT 'MESSAGE' CHECK (kind IN ('MESSAGE','RESOLUTION')),
  message      text NOT NULL CHECK (length(btrim(message)) BETWEEN 1 AND 500),
  created_at   timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS network_dispute_messages_order_idx ON network_dispute_messages (order_id, created_at);

CREATE OR REPLACE FUNCTION _net_dispute_history_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Dispute messages cannot be changed.' USING ERRCODE = '42501'; END $$;
DROP TRIGGER IF EXISTS network_dispute_messages_immutable ON network_dispute_messages;
CREATE TRIGGER network_dispute_messages_immutable BEFORE UPDATE OR DELETE ON network_dispute_messages FOR EACH ROW EXECUTE FUNCTION _net_dispute_history_guard();

ALTER TABLE network_dispute_messages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON network_dispute_messages FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION _net_dispute_history_guard() FROM PUBLIC, anon, authenticated;

-- the status an order's quantities say (internal)
CREATE OR REPLACE FUNCTION _net_receipt_status(p_order uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT CASE
    WHEN bool_or(qty_dispatched > qty_received) THEN CASE WHEN sum(qty_received) > 0 THEN 'PARTIALLY_RECEIVED' ELSE 'DISPATCHED' END
    WHEN bool_and(qty_dispatched = qty_confirmed) THEN 'RECEIVED'
    ELSE 'DISPATCHED' END
  FROM network_order_lines WHERE order_id = p_order
$$;
REVOKE ALL ON FUNCTION _net_receipt_status(uuid) FROM PUBLIC, anon, authenticated;

-- buyer: record what arrived
CREATE OR REPLACE FUNCTION network_receive_order(p_order_id uuid, p_client_reference text, p_lines jsonb DEFAULT NULL, p_note text DEFAULT NULL, p_shipment_id uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_o network_orders; v_prev jsonb; l record; ov jsonb; v_q numeric; v_any boolean := false; v_new text; v_s network_shipments; v_seen uuid[] := '{}'; e jsonb; v_ids uuid[];
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.receive');
  v_me := _net_me();
  v_o := _net_order_for_update(p_order_id, 'BUYER');
  v_prev := _pos_claim_op('network_receive', p_client_reference, md5(concat_ws('|', p_order_id, coalesce(p_lines::text, ''), coalesce(btrim(p_note), ''), coalesce(p_shipment_id::text, ''))));
  IF v_prev IS NOT NULL THEN RETURN v_prev; END IF;
  IF v_o.status = 'DISPUTED' THEN RAISE EXCEPTION 'This order has an open problem. Close it before recording what arrived.' USING ERRCODE = 'P0413'; END IF;
  IF v_o.status NOT IN ('DISPATCHED','PARTIALLY_RECEIVED') THEN RAISE EXCEPTION 'Goods can be received once they are marked as sent (this order is %).', lower(replace(v_o.status, '_', ' ')) USING ERRCODE = 'P0413'; END IF;
  IF length(coalesce(p_note, '')) > 300 THEN RAISE EXCEPTION 'The note is too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  IF p_lines IS NOT NULL THEN
    IF jsonb_typeof(p_lines) <> 'array' THEN RAISE EXCEPTION 'Lines must be a list.' USING ERRCODE = '22023'; END IF;
    SELECT array_agg(id) INTO v_ids FROM network_order_lines WHERE order_id = v_o.id;
    FOR e IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
      IF coalesce(e ->> 'line_id', '') !~ '^[0-9a-f-]{36}$' OR NOT ((e ->> 'line_id')::uuid = ANY (v_ids)) THEN RAISE EXCEPTION 'One of the lines is not on this order.' USING ERRCODE = '22023'; END IF;
      IF (e ->> 'line_id')::uuid = ANY (v_seen) THEN RAISE EXCEPTION 'A line appears twice.' USING ERRCODE = '22023'; END IF;
      v_seen := v_seen || (e ->> 'line_id')::uuid;
    END LOOP;
  END IF;
  IF p_shipment_id IS NOT NULL THEN
    SELECT * INTO v_s FROM network_shipments WHERE id = p_shipment_id AND order_id = v_o.id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'That trip is not on this order.' USING ERRCODE = '22023'; END IF;
    IF v_s.status = 'DELIVERED' THEN RAISE EXCEPTION 'That trip is already marked delivered.' USING ERRCODE = '22023'; END IF;
  END IF;
  FOR l IN SELECT * FROM network_order_lines WHERE order_id = v_o.id ORDER BY id LOOP
    ov := (SELECT x FROM jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) x WHERE (x ->> 'line_id')::uuid = l.id LIMIT 1);
    v_q := CASE WHEN p_lines IS NULL THEN l.qty_dispatched - l.qty_received ELSE coalesce((ov ->> 'quantity')::numeric, 0) END;
    IF v_q < 0 OR v_q > l.qty_dispatched - l.qty_received THEN RAISE EXCEPTION 'You can only receive what was sent and not yet received ("%").', l.product_name USING ERRCODE = '22023'; END IF;
    IF v_q > 0 THEN v_any := true; UPDATE network_order_lines SET qty_received = qty_received + v_q WHERE id = l.id; END IF;
  END LOOP;
  IF NOT v_any THEN RAISE EXCEPTION 'Nothing to receive.' USING ERRCODE = '22023'; END IF;
  v_new := _net_receipt_status(v_o.id);
  UPDATE network_orders SET status = v_new, updated_at = now() WHERE id = v_o.id;
  PERFORM _net_event(v_o.id, v_me, CASE WHEN v_new = 'RECEIVED' THEN 'RECEIVED' ELSE 'PARTIALLY_RECEIVED' END, jsonb_build_object('note', nullif(btrim(p_note), '')));
  IF p_shipment_id IS NOT NULL THEN
    UPDATE network_shipments SET status = 'DELIVERED', updated_at = now() WHERE id = v_s.id;
    PERFORM _net_ship_event(v_s.id, v_o.id, v_me, 'DELIVERED', jsonb_build_object('from', v_s.status, 'note', nullif(btrim(p_note), '')));
  END IF;
  RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true, 'order_id', v_o.id, 'order_ref', v_o.order_ref, 'status', v_new));
END $$;

-- either side: a short message while the order is disputed
CREATE OR REPLACE FUNCTION network_dispute_say(p_order_id uuid, p_client_reference text, p_message text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_o network_orders; v_side text; v_prev jsonb; v_since timestamptz; v_n integer;
BEGIN
  v_me := _net_me();
  SELECT CASE WHEN buyer_tenant = v_me THEN 'BUYER' WHEN supplier_tenant = v_me THEN 'SUPPLIER' END INTO v_side FROM network_orders WHERE id = p_order_id;
  IF v_side IS NULL THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  PERFORM pos_require(CASE WHEN v_side = 'BUYER' THEN 'purchases.create' ELSE 'sales.create' END);
  v_o := _net_order_for_update(p_order_id, v_side);
  v_prev := _pos_claim_op('network_dispute_say', p_client_reference, md5(concat_ws('|', p_order_id, v_side, coalesce(btrim(p_message), ''))));
  IF v_prev IS NOT NULL THEN RETURN v_prev; END IF;
  IF v_o.status <> 'DISPUTED' THEN RAISE EXCEPTION 'There is no open problem on this order.' USING ERRCODE = 'P0413'; END IF;
  IF coalesce(length(btrim(p_message)), 0) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Write a message of up to 500 characters.' USING ERRCODE = '22023'; END IF;
  SELECT max(created_at) INTO v_since FROM network_order_events WHERE order_id = v_o.id AND event = 'DISPUTED';
  SELECT count(*) INTO v_n FROM network_dispute_messages WHERE order_id = v_o.id AND created_at >= coalesce(v_since, '-infinity');
  IF v_n >= 30 THEN RAISE EXCEPTION 'This problem already has 30 messages. Resolve it or contact support.' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_dispute_messages (order_id, actor_tenant, actor_staff, side, message) VALUES (v_o.id, v_me, _net_staff(), v_side, btrim(p_message));
  PERFORM _net_event(v_o.id, v_me, 'DISPUTE_MESSAGE', NULL);
  RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true));
END $$;

-- buyer: close the problem
CREATE OR REPLACE FUNCTION network_dispute_resolve(p_order_id uuid, p_client_reference text, p_note text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_o network_orders; v_prev jsonb; v_new text;
BEGIN
  PERFORM pos_require('purchases.create');
  v_me := _net_me();
  v_o := _net_order_for_update(p_order_id, 'BUYER');
  v_prev := _pos_claim_op('network_dispute_resolve', p_client_reference, md5(concat_ws('|', p_order_id, coalesce(btrim(p_note), ''))));
  IF v_prev IS NOT NULL THEN RETURN v_prev; END IF;
  IF v_o.status <> 'DISPUTED' THEN RAISE EXCEPTION 'There is no open problem on this order.' USING ERRCODE = 'P0413'; END IF;
  IF coalesce(length(btrim(p_note)), 0) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Say briefly how it was settled (up to 500 characters).' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_dispute_messages (order_id, actor_tenant, actor_staff, side, kind, message) VALUES (v_o.id, v_me, _net_staff(), 'BUYER', 'RESOLUTION', btrim(p_note));
  v_new := _net_receipt_status(v_o.id);
  UPDATE network_orders SET status = v_new, updated_at = now() WHERE id = v_o.id;
  PERFORM _net_event(v_o.id, v_me, 'DISPUTE_RESOLVED', jsonb_build_object('status', v_new));
  RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true, 'status', v_new));
END $$;

-- both sides: the reason, the messages and whether it is open
CREATE OR REPLACE FUNCTION network_order_dispute(p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_o network_orders; v_ev network_order_events; v_state text; v_last timestamptz;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.receive', 'sales.view', 'sales.create');
  v_me := _net_me();
  SELECT * INTO v_o FROM network_orders WHERE id = p_order_id AND (buyer_tenant = v_me OR supplier_tenant = v_me);
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_ev FROM network_order_events WHERE order_id = v_o.id AND event = 'DISPUTED' ORDER BY created_at DESC, id DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', true, 'state', 'NONE', 'messages', '[]'::jsonb); END IF;
  v_state := CASE WHEN v_o.status = 'DISPUTED' THEN 'OPEN' ELSE 'RESOLVED' END;
  RETURN jsonb_build_object('ok', true, 'state', v_state, 'reason', v_ev.detail ->> 'reason', 'raised_at', v_ev.created_at, 'raised_by_me', v_ev.actor_tenant = v_me,
    'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('side', m.side, 'by_me', m.actor_tenant = v_me, 'kind', m.kind, 'message', m.message, 'at', m.created_at) ORDER BY m.created_at, m.id)
                          FROM network_dispute_messages m WHERE m.order_id = v_o.id AND m.created_at >= v_ev.created_at), '[]'::jsonb));
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['network_receive_order(uuid,text,jsonb,text,uuid)', 'network_dispute_say(uuid,text,text)', 'network_dispute_resolve(uuid,text,text)', 'network_order_dispute(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
