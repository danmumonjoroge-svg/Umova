-- Umova Market: vetted independent transporters (a third way to receive goods, besides collection and the shop's own delivery).
-- Rules: a staff member approves every transporter; shoppers see name, vehicle, vehicle number, rating and distance FROM THE SHOP (rounded to 0.5 km);
-- the transporter's phone is only given for the transporter the shopper chose; the platform never sets or guesses a transport charge;
-- once the shop hands the goods over, the transporter is responsible for loss or damage.
DO $$ BEGIN
  IF to_regclass('public.market_transporters') IS NULL THEN RAISE EXCEPTION 'Apply 0001_market_schema.sql first.'; END IF;
END $$;

CREATE OR REPLACE FUNCTION _mkt_trating(p_transporter uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object('avg', CASE WHEN count(*) = 0 THEN NULL ELSE round(avg(rating), 1) END, 'count', count(*)) FROM market_transporter_ratings WHERE transporter_id = p_transporter
$$;
REVOKE ALL ON FUNCTION _mkt_trating(uuid) FROM PUBLIC, anon, authenticated;

-- a driver applies (or updates their details). A change to who or what is being vetted sends an approved transporter back for approval.
CREATE OR REPLACE FUNCTION market_transporter_apply(p_name text, p_phone text, p_vehicle_type text, p_vehicle_reg text, p_load_kg integer DEFAULT NULL, p_base_town text DEFAULT NULL,
  p_areas text[] DEFAULT '{}', p_lat numeric DEFAULT NULL, p_lng numeric DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_u uuid := _mkt_buyer(); t market_transporters; v_reg text := upper(regexp_replace(coalesce(p_vehicle_reg, ''), '\s+', ' ', 'g'));
BEGIN
  IF coalesce(length(btrim(p_name)), 0) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'Enter your name.' USING ERRCODE = '22023'; END IF;
  IF btrim(coalesce(p_phone, '')) !~ '^\+?[0-9 ]{7,16}$' THEN RAISE EXCEPTION 'Enter a phone number with digits only.' USING ERRCODE = '22023'; END IF;
  IF p_vehicle_type NOT IN ('BODA','TUKTUK','CAR','PICKUP','VAN','LORRY') THEN RAISE EXCEPTION 'Choose a vehicle type.' USING ERRCODE = '22023'; END IF;
  IF length(btrim(v_reg)) NOT BETWEEN 4 AND 12 THEN RAISE EXCEPTION 'Enter the vehicle registration number.' USING ERRCODE = '22023'; END IF;
  IF coalesce(array_length(p_areas, 1), 0) > 20 THEN RAISE EXCEPTION 'At most 20 areas.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO t FROM market_transporters WHERE user_id = v_u FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO market_transporters (user_id, name, phone, vehicle_type, vehicle_reg, load_kg, base_town, areas, latitude, longitude)
    VALUES (v_u, btrim(p_name), btrim(p_phone), p_vehicle_type, btrim(v_reg), p_load_kg, nullif(btrim(p_base_town), ''), coalesce(p_areas, '{}'), p_lat, p_lng);
    RETURN jsonb_build_object('ok', true, 'status', 'PENDING');
  END IF;
  IF t.status = 'SUSPENDED' THEN RAISE EXCEPTION 'This account is suspended. Contact support.' USING ERRCODE = 'P0413'; END IF;
  UPDATE market_transporters SET name = btrim(p_name), phone = btrim(p_phone), vehicle_type = p_vehicle_type, vehicle_reg = btrim(v_reg), load_kg = p_load_kg, base_town = nullif(btrim(p_base_town), ''),
    areas = coalesce(p_areas, '{}'), latitude = p_lat, longitude = p_lng, updated_at = now(),
    status = CASE WHEN t.status = 'APPROVED' AND (t.name <> btrim(p_name) OR t.vehicle_type <> p_vehicle_type OR t.vehicle_reg <> btrim(v_reg)) THEN 'PENDING' WHEN t.status = 'REJECTED' THEN 'PENDING' ELSE t.status END
   WHERE id = t.id RETURNING status INTO t.status;
  RETURN jsonb_build_object('ok', true, 'status', t.status);
END $$;

CREATE OR REPLACE FUNCTION market_my_transporter() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE t market_transporters;
BEGIN
  SELECT * INTO t FROM market_transporters WHERE user_id = _mkt_buyer();
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', true, 'exists', false); END IF;
  RETURN jsonb_build_object('ok', true, 'exists', true, 'name', t.name, 'phone', t.phone, 'vehicle_type', t.vehicle_type, 'vehicle_reg', t.vehicle_reg, 'load_kg', t.load_kg, 'base_town', t.base_town,
    'areas', t.areas, 'status', t.status, 'vetted_note', t.vetted_note, 'rating', _mkt_trating(t.id));
END $$;

-- staff only (service role): approve, reject or suspend after checking ID, licence and vehicle
CREATE OR REPLACE FUNCTION market_transporter_review(p_public_id uuid, p_status text, p_note text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_status NOT IN ('APPROVED','REJECTED','SUSPENDED') THEN RAISE EXCEPTION 'Unknown status.' USING ERRCODE = '22023'; END IF;
  UPDATE market_transporters SET status = p_status, vetted_at = now(), vetted_note = nullif(btrim(p_note), ''), updated_at = now() WHERE public_id = p_public_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transporter not found.' USING ERRCODE = 'P0404'; END IF;
  RETURN jsonb_build_object('ok', true, 'status', p_status);
END $$;

-- approved transporters near a shop. Distance is measured from the SHOP (kept private) to the transporter's base, straight-line, rounded to 0.5 km.
-- Without coordinates on either side, a transporter is listed only when its areas include the shop's town. No phone number is returned.
CREATE OR REPLACE FUNCTION market_find_transporters(p_seller_id uuid, p_radius_km numeric DEFAULT 20, p_vehicle text DEFAULT NULL, p_limit integer DEFAULT 20) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE s market_seller_profiles; v_out jsonb;
BEGIN
  PERFORM _mkt_buyer();
  IF p_radius_km IS NULL OR p_radius_km <= 0 OR p_radius_km > 200 THEN RAISE EXCEPTION 'The distance must be between 0 and 200 km.' USING ERRCODE = '22023'; END IF;
  IF p_vehicle IS NOT NULL AND p_vehicle NOT IN ('BODA','TUKTUK','CAR','PICKUP','VAN','LORRY') THEN RAISE EXCEPTION 'Unknown vehicle type.' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'P0404'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('transporter_id', x.public_id, 'name', x.name, 'vehicle_type', x.vehicle_type, 'vehicle_reg', x.vehicle_reg, 'load_kg', x.load_kg,
      'base_town', x.base_town, 'rating', x.rating, 'distance_km', x.km, 'distance_kind', CASE WHEN x.km IS NULL THEN NULL ELSE 'STRAIGHT_LINE' END,
      'jobs_completed', x.jobs) ORDER BY x.km NULLS LAST, (x.rating ->> 'avg')::numeric DESC NULLS LAST, x.name), '[]'::jsonb) INTO v_out
  FROM (SELECT t.*, _mkt_km(s.latitude, s.longitude, t.latitude, t.longitude) AS km, _mkt_trating(t.id) AS rating,
               (SELECT count(*) FROM market_orders o WHERE o.transporter_id = t.id AND o.status = 'COMPLETED') AS jobs
          FROM market_transporters t WHERE t.status = 'APPROVED' AND (p_vehicle IS NULL OR t.vehicle_type = p_vehicle)) x
  WHERE (x.km IS NOT NULL AND x.km <= p_radius_km) OR (x.km IS NULL AND s.town IS NOT NULL AND s.town = ANY (x.areas))
  LIMIT greatest(1, least(coalesce(p_limit, 20), 50));
  RETURN jsonb_build_object('ok', true, 'items', v_out);
END $$;

-- after the purchase is completed, the shopper rates the transporter (once)
CREATE OR REPLACE FUNCTION market_rate_transporter(p_order_id uuid, p_rating integer, p_comment text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_u uuid := _mkt_buyer(); o market_orders;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_u FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF o.fulfilment <> 'TRANSPORTER' OR o.transporter_id IS NULL THEN RAISE EXCEPTION 'This order had no transporter.' USING ERRCODE = 'P0413'; END IF;
  IF o.status <> 'COMPLETED' THEN RAISE EXCEPTION 'You can rate the transporter once you have confirmed receipt.' USING ERRCODE = 'P0413'; END IF;
  IF p_rating IS NULL OR p_rating NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'Ratings are whole numbers from 1 to 5.' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_comment, '')) > 500 THEN RAISE EXCEPTION 'The comment is too long (500 characters at most).' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM market_transporter_ratings WHERE order_id = o.id) THEN RAISE EXCEPTION 'You have already rated this transporter.' USING ERRCODE = 'P0413'; END IF;
  INSERT INTO market_transporter_ratings (order_id, buyer_id, transporter_id, rating, comment) VALUES (o.id, v_u, o.transporter_id, p_rating, nullif(btrim(p_comment), ''));
  PERFORM _mkt_event(o.id, 'BUYER', 'TRANSPORTER_RATED', NULL);
  RETURN jsonb_build_object('ok', true);
END $$;

-- goods lost, damaged or late after hand-over: the transporter is responsible, so the report is filed against the transporter (staff follow it up)
CREATE OR REPLACE FUNCTION market_report_delivery_problem(p_order_id uuid, p_kind text, p_note text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_u uuid := _mkt_buyer(); o market_orders;
BEGIN
  IF p_kind NOT IN ('LOST','DAMAGED','LATE') THEN RAISE EXCEPTION 'Choose lost, damaged or late.' USING ERRCODE = '22023'; END IF;
  IF coalesce(length(btrim(p_note)), 0) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION 'Describe the problem briefly (3 to 500 characters).' USING ERRCODE = '22023'; END IF;
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_u FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF o.fulfilment <> 'TRANSPORTER' OR o.transporter_id IS NULL THEN RAISE EXCEPTION 'This order had no transporter.' USING ERRCODE = 'P0413'; END IF;
  IF o.status NOT IN ('COLLECTED','COMPLETED') THEN RAISE EXCEPTION 'The goods have not been handed to the transporter yet.' USING ERRCODE = 'P0413'; END IF;
  IF EXISTS (SELECT 1 FROM market_delivery_reports WHERE order_id = o.id AND kind = p_kind) THEN RAISE EXCEPTION 'You have already reported this.' USING ERRCODE = 'P0413'; END IF;
  INSERT INTO market_delivery_reports (order_id, buyer_id, transporter_id, kind, note) VALUES (o.id, v_u, o.transporter_id, p_kind, btrim(p_note));
  PERFORM _mkt_event(o.id, 'BUYER', 'DELIVERY_PROBLEM', jsonb_build_object('kind', p_kind));
  RETURN jsonb_build_object('ok', true);
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['market_transporter_apply(text,text,text,text,integer,text,text[],numeric,numeric)', 'market_my_transporter()', 'market_find_transporters(uuid,numeric,text,integer)',
                           'market_rate_transporter(uuid,integer,text)', 'market_report_delivery_problem(uuid,text,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  REVOKE ALL ON FUNCTION market_transporter_review(uuid, text, text) FROM PUBLIC, anon, authenticated;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN GRANT EXECUTE ON FUNCTION market_transporter_review(uuid, text, text) TO service_role; END IF;
END $$;
