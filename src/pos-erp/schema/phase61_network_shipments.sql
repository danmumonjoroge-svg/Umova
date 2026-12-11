-- phase61_network_shipments.sql   (Umova Supply Chain Network, Phase 6: shipments and dispatch milestones)
-- STATUS: written for a STAGING database only. NOT run on any real database. Read "BEFORE YOU RUN" first.
-- Blueprint: NETWORK_EXPANSION_PHASE1_AUDIT.md, journeys 3.3 to 3.5 and 6.5 (allowed transitions, immutable events). Needs phase60 (not strictly; phase36 is enough, it is kept in order).
--
-- WHAT IT DOES
--   After a supplier marks goods as sent (network_dispatch_order, unchanged), the supplier can record HOW they travel:
--     * network_add_shipment: one trip with a vehicle label (for example a registration number), an optional driver name and phone,
--       an optional expected delivery date and a note. Up to 10 trips per order (several vehicles, or several days). Only for DELIVERY
--       orders in status DISPATCHED. Safe to retry (phase35 ledger).
--     * network_update_shipment: the supplier moves a trip forward: DISPATCHED -> IN_TRANSIT -> ARRIVED -> OUT_FOR_DELIVERY, or
--       IN_TRANSIT -> OUT_FOR_DELIVERY. Nothing else is allowed, nothing goes backwards. The same step again is a harmless no-op.
--     * network_order_shipments: the buyer and the supplier of the order read the trips and their history. Nobody else can.
--   Every change adds a row to an append-only history (updates and deletes are refused by a trigger).
--   * 2 new locked tables, 5 new functions (1 internal). Nothing earlier is changed or replaced.
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * It does NOT mark an order received, delivered or paid. There is no "DELIVERED" step: only the buyer's receipt (a later phase, with
--     stock and purchase records) can say goods arrived. OUT_FOR_DELIVERY is the last step a supplier can record.
--   * It does not change network_dispatch_order, network_get_order or the order status.
--   * No tracking by GPS, no proof-of-delivery photo or signature, no consolidated shipments across orders (phase 4B), no editing of a trip's
--     vehicle, driver or date after it is created (add another trip, or ask for that in a later phase).
--   * The driver's name and phone ARE shown to the buyer of that order (they need them at the door). Nobody else sees them. Owner to confirm.
--
-- BEFORE YOU RUN: phase35 and phase36 must be applied (phase59 and phase60 are the previous phases). Re-running this file is safe.
-- ROLLBACK: DROP FUNCTION network_add_shipment(uuid,text,text,text,text,date,text); DROP FUNCTION network_update_shipment(uuid,text,text);
--   DROP FUNCTION network_order_shipments(uuid); DROP FUNCTION _net_ship_event(uuid,uuid,uuid,text,jsonb); DROP TABLE network_shipment_events, network_shipments;
--   (loses the trip records only; orders are untouched)

DO $$ BEGIN
  IF to_regclass('public.network_orders') IS NULL OR to_regprocedure('network_dispatch_order(uuid,text,jsonb,text)') IS NULL
     OR to_regprocedure('_net_order_for_update(uuid,text)') IS NULL OR to_regprocedure('_pos_claim_op(text,text,text)') IS NULL OR to_regprocedure('_net_today()') IS NULL THEN
    RAISE EXCEPTION 'phase61 needs phase35, phase36 and phase56 (for _net_today). Apply them first.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS network_shipments (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id      uuid NOT NULL REFERENCES network_orders(id),
  shipment_no   integer NOT NULL CHECK (shipment_no >= 1),
  status        text NOT NULL DEFAULT 'DISPATCHED' CHECK (status IN ('DISPATCHED','IN_TRANSIT','ARRIVED','OUT_FOR_DELIVERY')),
  vehicle_label text NOT NULL CHECK (length(btrim(vehicle_label)) BETWEEN 2 AND 60),
  driver_name   text CHECK (driver_name IS NULL OR length(btrim(driver_name)) BETWEEN 2 AND 80),
  driver_phone  text CHECK (driver_phone IS NULL OR driver_phone ~ '^\+?[0-9 ]{7,16}$'),
  expected_date date,
  note          text CHECK (note IS NULL OR length(note) <= 300),
  created_by    uuid,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (order_id, shipment_no)
);
CREATE TABLE IF NOT EXISTS network_shipment_events (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  shipment_id  uuid NOT NULL REFERENCES network_shipments(id),
  order_id     uuid NOT NULL,
  actor_tenant uuid NOT NULL,
  actor_staff  uuid,
  event        text NOT NULL,
  detail       jsonb,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS network_shipment_events_ship_idx ON network_shipment_events (shipment_id, created_at);

CREATE OR REPLACE FUNCTION _net_ship_history_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Shipment history cannot be changed.' USING ERRCODE = '42501'; END $$;
DROP TRIGGER IF EXISTS network_shipment_events_immutable ON network_shipment_events;
CREATE TRIGGER network_shipment_events_immutable BEFORE UPDATE OR DELETE ON network_shipment_events FOR EACH ROW EXECUTE FUNCTION _net_ship_history_guard();

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['network_shipments','network_shipment_events'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM PUBLIC, anon, authenticated', t);
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION _net_ship_event(p_ship uuid, p_order uuid, p_tenant uuid, p_event text, p_detail jsonb) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  INSERT INTO network_shipment_events (shipment_id, order_id, actor_tenant, actor_staff, event, detail) VALUES (p_ship, p_order, p_tenant, _net_staff(), p_event, p_detail)
$$;

-- supplier: record a trip for an order that has been marked as sent
CREATE OR REPLACE FUNCTION network_add_shipment(
  p_order_id uuid, p_client_reference text, p_vehicle text, p_driver_name text DEFAULT NULL, p_driver_phone text DEFAULT NULL,
  p_expected_date date DEFAULT NULL, p_note text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_o network_orders; v_prev jsonb; v_no integer; v_id uuid;
BEGIN
  PERFORM pos_require('sales.create');
  v_me := _net_me();
  v_o := _net_order_for_update(p_order_id, 'SUPPLIER');
  v_prev := _pos_claim_op('network_shipment', p_client_reference, md5(concat_ws('|', p_order_id, coalesce(btrim(p_vehicle), ''), coalesce(btrim(p_driver_name), ''), coalesce(btrim(p_driver_phone), ''),
            coalesce(p_expected_date::text, ''), coalesce(btrim(p_note), ''))));
  IF v_prev IS NOT NULL THEN RETURN v_prev; END IF;
  IF v_o.delivery_method <> 'DELIVERY' THEN RAISE EXCEPTION 'The buyer collects this order, so there is no delivery trip to record.' USING ERRCODE = '22023'; END IF;
  IF v_o.status <> 'DISPATCHED' THEN RAISE EXCEPTION 'Trips can be recorded once the order is marked as sent (it is %).', lower(replace(v_o.status, '_', ' ')) USING ERRCODE = 'P0413'; END IF;
  IF coalesce(length(btrim(p_vehicle)), 0) NOT BETWEEN 2 AND 60 THEN RAISE EXCEPTION 'Enter the vehicle, for example its registration number.' USING ERRCODE = '22023'; END IF;
  IF nullif(btrim(p_driver_name), '') IS NOT NULL AND length(btrim(p_driver_name)) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'The driver name is too short or too long.' USING ERRCODE = '22023'; END IF;
  IF nullif(btrim(p_driver_phone), '') IS NOT NULL AND btrim(p_driver_phone) !~ '^\+?[0-9 ]{7,16}$' THEN RAISE EXCEPTION 'Enter the driver phone with digits only, for example 0712 345 678.' USING ERRCODE = '22023'; END IF;
  IF p_expected_date IS NOT NULL AND p_expected_date < _net_today() THEN RAISE EXCEPTION 'The expected date cannot be in the past.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_note, '')) > 300 THEN RAISE EXCEPTION 'The note is too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  SELECT coalesce(max(shipment_no), 0) + 1 INTO v_no FROM network_shipments WHERE order_id = v_o.id;
  IF v_no > 10 THEN RAISE EXCEPTION 'An order can have at most 10 trips.' USING ERRCODE = '22023'; END IF;
  INSERT INTO network_shipments (order_id, shipment_no, vehicle_label, driver_name, driver_phone, expected_date, note, created_by)
  VALUES (v_o.id, v_no, btrim(p_vehicle), nullif(btrim(p_driver_name), ''), nullif(btrim(p_driver_phone), ''), p_expected_date, nullif(btrim(p_note), ''), _net_staff())
  RETURNING id INTO v_id;
  PERFORM _net_ship_event(v_id, v_o.id, v_me, 'DISPATCHED', jsonb_build_object('shipment_no', v_no));
  RETURN _pos_finish_op(p_client_reference, jsonb_build_object('ok', true, 'shipment_id', v_id, 'shipment_no', v_no, 'status', 'DISPATCHED'));
END $$;

-- supplier: move a trip forward (forward only; same step again does nothing)
CREATE OR REPLACE FUNCTION network_update_shipment(p_shipment_id uuid, p_status text, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; s network_shipments; v_o network_orders;
BEGIN
  PERFORM pos_require('sales.create');
  v_me := _net_me();
  IF p_status NOT IN ('IN_TRANSIT','ARRIVED','OUT_FOR_DELIVERY') THEN RAISE EXCEPTION 'Choose In transit, Arrived or Out for delivery.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_note, '')) > 300 THEN RAISE EXCEPTION 'The note is too long (300 characters at most).' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM network_shipments WHERE id = p_shipment_id AND order_id IN (SELECT id FROM network_orders WHERE supplier_tenant = v_me) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Trip not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_o FROM network_orders WHERE id = s.order_id FOR UPDATE;
  IF s.status = p_status THEN RETURN jsonb_build_object('ok', true, 'shipment_id', s.id, 'status', s.status, 'duplicate', true); END IF;
  IF v_o.status NOT IN ('DISPATCHED','PARTIALLY_RECEIVED') THEN RAISE EXCEPTION 'This order is %, so its trips can no longer be changed.', lower(replace(v_o.status, '_', ' ')) USING ERRCODE = 'P0413'; END IF;
  IF NOT ((s.status = 'DISPATCHED' AND p_status = 'IN_TRANSIT') OR (s.status = 'IN_TRANSIT' AND p_status IN ('ARRIVED','OUT_FOR_DELIVERY')) OR (s.status = 'ARRIVED' AND p_status = 'OUT_FOR_DELIVERY')) THEN
    RAISE EXCEPTION 'A trip that is % cannot go to %.', lower(replace(s.status, '_', ' ')), lower(replace(p_status, '_', ' ')) USING ERRCODE = 'P0413';
  END IF;
  UPDATE network_shipments SET status = p_status, updated_at = now() WHERE id = s.id;
  PERFORM _net_ship_event(s.id, s.order_id, v_me, p_status, jsonb_build_object('from', s.status, 'note', nullif(btrim(p_note), '')));
  RETURN jsonb_build_object('ok', true, 'shipment_id', s.id, 'status', p_status, 'duplicate', false);
END $$;

-- buyer and supplier of the order: the trips and their history
CREATE OR REPLACE FUNCTION network_order_shipments(p_order_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_o network_orders;
BEGIN
  PERFORM pos_require('purchases.create', 'inventory.receive', 'sales.view', 'sales.create');
  v_me := _net_me();
  SELECT * INTO v_o FROM network_orders WHERE id = p_order_id AND (buyer_tenant = v_me OR supplier_tenant = v_me);
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object(
      'shipment_id', s.id, 'shipment_no', s.shipment_no, 'status', s.status, 'vehicle', s.vehicle_label, 'driver_name', s.driver_name, 'driver_phone', s.driver_phone,
      'expected_date', s.expected_date, 'note', s.note, 'created_at', s.created_at, 'updated_at', s.updated_at,
      'events', coalesce((SELECT jsonb_agg(jsonb_build_object('event', e.event, 'at', e.created_at, 'by_me', e.actor_tenant = v_me, 'note', e.detail ->> 'note') ORDER BY e.created_at, e.id)
                          FROM network_shipment_events e WHERE e.shipment_id = s.id), '[]'::jsonb)) ORDER BY s.shipment_no)
    FROM network_shipments s WHERE s.order_id = v_o.id), '[]'::jsonb);
END $$;

DO $$ DECLARE f text; BEGIN
  REVOKE ALL ON FUNCTION _net_ship_event(uuid,uuid,uuid,text,jsonb) FROM PUBLIC, anon, authenticated;
  FOREACH f IN ARRAY ARRAY['network_add_shipment(uuid,text,text,text,text,date,text)', 'network_update_shipment(uuid,text,text)', 'network_order_shipments(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END $$;
