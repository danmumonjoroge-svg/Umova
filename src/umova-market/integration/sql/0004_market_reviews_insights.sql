-- 0004_market_reviews_insights.sql   (Umova Market, part 4 of 5: verified reviews, price reports, seller dashboard, My Shopping Insights)
-- STATUS: STAGING only. Needs 0001 to 0003. Re-runnable.
-- A review exists only for a COMPLETED order of the signed-in shopper (one per order, within 60 days). The seller may reply once. Nobody can edit a review; hiding one is a
-- platform-staff action (market_set_review_status, service role only: there is no staff screen yet). Insights are private to the shopper: nothing here is readable by a seller.
-- Errors: 22023 bad input; 42501 not yours; P0413 wrong state (not completed / already reviewed / already replied).

CREATE OR REPLACE FUNCTION market_submit_review(p_order_id uuid, p_ratings jsonb, p_comment text DEFAULT NULL, p_products jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer(); o market_orders; v_id uuid; k text; v numeric; e jsonb;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_buyer FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  IF o.status <> 'COMPLETED' THEN RAISE EXCEPTION 'Only completed purchases can be reviewed. Confirm that you received the goods first.' USING ERRCODE = 'P0413'; END IF;
  IF EXISTS (SELECT 1 FROM market_reviews WHERE order_id = o.id) THEN RAISE EXCEPTION 'You have already reviewed this order.' USING ERRCODE = 'P0413'; END IF;
  IF o.completed_at < now() - interval '60 days' THEN RAISE EXCEPTION 'Reviews can be given within 60 days of receiving the goods.' USING ERRCODE = '22023'; END IF;
  IF p_ratings IS NULL OR jsonb_typeof(p_ratings) <> 'object' OR (p_ratings ->> 'overall') IS NULL THEN RAISE EXCEPTION 'Give an overall rating from 1 to 5.' USING ERRCODE = '22023'; END IF;
  FOR k, v IN SELECT key, value::text::numeric FROM jsonb_each(p_ratings) LOOP
    IF k NOT IN ('overall','quality','description','price','communication','preparation','fulfilment') THEN RAISE EXCEPTION 'Unknown rating "%".', k USING ERRCODE = '22023'; END IF;
    IF v <> trunc(v) OR v < 1 OR v > 5 THEN RAISE EXCEPTION 'Ratings are whole numbers from 1 to 5.' USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF length(coalesce(p_comment, '')) > 500 THEN RAISE EXCEPTION 'The comment is too long (500 characters at most).' USING ERRCODE = '22023'; END IF;
  INSERT INTO market_reviews (order_id, buyer_id, seller_tenant, seller_public_id, r_overall, r_quality, r_description, r_price, r_communication, r_preparation, r_fulfilment, comment)
  VALUES (o.id, v_buyer, o.seller_tenant, o.seller_public_id, (p_ratings ->> 'overall')::smallint, (p_ratings ->> 'quality')::smallint, (p_ratings ->> 'description')::smallint, (p_ratings ->> 'price')::smallint,
          (p_ratings ->> 'communication')::smallint, (p_ratings ->> 'preparation')::smallint, (p_ratings ->> 'fulfilment')::smallint, nullif(btrim(p_comment), '')) RETURNING id INTO v_id;
  IF p_products IS NOT NULL THEN
    IF jsonb_typeof(p_products) <> 'array' OR jsonb_array_length(p_products) > 40 THEN RAISE EXCEPTION 'Product ratings must be a list.' USING ERRCODE = '22023'; END IF;
    FOR e IN SELECT * FROM jsonb_array_elements(p_products) LOOP
      IF (e ->> 'rating')::numeric NOT BETWEEN 1 AND 5 OR (e ->> 'rating')::numeric <> trunc((e ->> 'rating')::numeric) THEN RAISE EXCEPTION 'Ratings are whole numbers from 1 to 5.' USING ERRCODE = '22023'; END IF;
      IF NOT EXISTS (SELECT 1 FROM market_order_lines WHERE order_id = o.id AND listing_id = (e ->> 'listing_id')::uuid) THEN RAISE EXCEPTION 'You can only rate products you received in this order.' USING ERRCODE = '22023'; END IF;
      INSERT INTO market_product_ratings (review_id, listing_id, rating) VALUES (v_id, (e ->> 'listing_id')::uuid, (e ->> 'rating')::smallint) ON CONFLICT DO NOTHING;
    END LOOP;
  END IF;
  PERFORM _mkt_event(o.id, 'BUYER', 'REVIEWED', NULL);
  RETURN jsonb_build_object('ok', true, 'review_id', v_id);
END $$;

CREATE OR REPLACE FUNCTION market_seller_reply_review(p_review_id uuid, p_text text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r market_reviews;
BEGIN
  PERFORM pos_require('sales.create');
  SELECT * INTO r FROM market_reviews WHERE id = p_review_id AND seller_tenant = _mkt_seller() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Review not found.' USING ERRCODE = '42501'; END IF;
  IF r.reply IS NOT NULL THEN RAISE EXCEPTION 'You have already replied to this review.' USING ERRCODE = 'P0413'; END IF;
  IF coalesce(length(btrim(p_text)), 0) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'Write a reply of up to 500 characters.' USING ERRCODE = '22023'; END IF;
  UPDATE market_reviews SET reply = btrim(p_text), replied_at = now() WHERE id = r.id;
  RETURN jsonb_build_object('ok', true);
END $$;

-- platform staff only (granted to service_role when that role exists): hide or restore a review that breaks the rules
CREATE OR REPLACE FUNCTION market_set_review_status(p_review_id uuid, p_status text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_status NOT IN ('VISIBLE','HIDDEN') THEN RAISE EXCEPTION 'Unknown status.' USING ERRCODE = '22023'; END IF;
  UPDATE market_reviews SET status = p_status WHERE id = p_review_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Review not found.' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('ok', true, 'status', p_status);
END $$;

-- a shopper reports that what they were charged differs from the advertised price (one report per order line)
CREATE OR REPLACE FUNCTION market_report_price(p_order_id uuid, p_listing_id uuid, p_charged numeric, p_note text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer(); o market_orders; l market_order_lines;
BEGIN
  SELECT * INTO o FROM market_orders WHERE id = p_order_id AND buyer_id = v_buyer;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO l FROM market_order_lines WHERE order_id = o.id AND listing_id = p_listing_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'That product is not in this order.' USING ERRCODE = '22023'; END IF;
  IF p_charged IS NULL OR p_charged < 0 OR p_charged > 10000000 THEN RAISE EXCEPTION 'Enter the price you were charged.' USING ERRCODE = '22023'; END IF;
  IF coalesce(length(btrim(p_note)), 0) NOT BETWEEN 3 AND 500 THEN RAISE EXCEPTION 'Describe the difference briefly (3 to 500 characters).' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM market_price_reports WHERE order_id = o.id AND listing_id = l.listing_id) THEN RAISE EXCEPTION 'You have already reported this item.' USING ERRCODE = 'P0413'; END IF;
  INSERT INTO market_price_reports (buyer_id, order_id, listing_id, seller_tenant, advertised, charged, note) VALUES (v_buyer, o.id, l.listing_id, o.seller_tenant, l.unit_price, p_charged, btrim(p_note));
  RETURN jsonb_build_object('ok', true);
END $$;

-- the seller's own performance (spec 14): ratings, complaints, price reports, speed. Never the shoppers' identities.
CREATE OR REPLACE FUNCTION market_seller_dashboard(p_days integer DEFAULT 90) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_me uuid; v_pub uuid; v_since timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 90), 7), 730));
BEGIN
  PERFORM pos_require('sales.view', 'sales.create');
  v_me := _mkt_seller();
  SELECT public_id INTO v_pub FROM market_seller_profiles WHERE tenant_id = v_me;
  IF v_pub IS NULL THEN RETURN jsonb_build_object('ok', true, 'exists', false); END IF;
  RETURN jsonb_build_object('ok', true, 'exists', true, 'rating', _mkt_rating(v_pub),
    'averages', (SELECT jsonb_build_object('quality', round(avg(r_quality), 1), 'description', round(avg(r_description), 1), 'price', round(avg(r_price), 1), 'communication', round(avg(r_communication), 1),
                 'preparation', round(avg(r_preparation), 1), 'fulfilment', round(avg(r_fulfilment), 1)) FROM market_reviews WHERE seller_tenant = v_me AND status = 'VISIBLE' AND created_at >= v_since),
    'complaints', (SELECT count(*) FROM market_reviews WHERE seller_tenant = v_me AND status = 'VISIBLE' AND created_at >= v_since AND r_overall <= 2),
    'unreplied', (SELECT count(*) FROM market_reviews WHERE seller_tenant = v_me AND status = 'VISIBLE' AND reply IS NULL),
    'price_reports_open', (SELECT count(*) FROM market_price_reports WHERE seller_tenant = v_me AND status = 'OPEN'),
    'frequently_reported', coalesce((SELECT jsonb_agg(jsonb_build_object('title', t.title, 'reports', t.n) ORDER BY t.n DESC) FROM (
        SELECT li.title, count(*) AS n FROM market_price_reports pr JOIN market_listings li ON li.id = pr.listing_id WHERE pr.seller_tenant = v_me AND pr.created_at >= v_since GROUP BY li.title ORDER BY count(*) DESC LIMIT 5) t), '[]'::jsonb),
    'orders', jsonb_build_object('received', (SELECT count(*) FROM market_orders WHERE seller_tenant = v_me AND created_at >= v_since),
        'rejected', (SELECT count(*) FROM market_orders WHERE seller_tenant = v_me AND created_at >= v_since AND status = 'REJECTED'),
        'completed', (SELECT count(*) FROM market_orders WHERE seller_tenant = v_me AND created_at >= v_since AND status = 'COMPLETED'),
        'avg_hours_to_ready', (SELECT round(avg(extract(epoch FROM (e.created_at - o.created_at)) / 3600)::numeric, 1) FROM market_orders o JOIN LATERAL
            (SELECT created_at FROM market_order_events WHERE order_id = o.id AND event = 'READY' ORDER BY id LIMIT 1) e ON true WHERE o.seller_tenant = v_me AND o.created_at >= v_since)),
    'trend', coalesce((SELECT jsonb_agg(jsonb_build_object('month', m, 'avg', a, 'count', c) ORDER BY m) FROM (
        SELECT to_char(created_at AT TIME ZONE 'Africa/Nairobi', 'YYYY-MM') AS m, round(avg(r_overall), 1) AS a, count(*) AS c FROM market_reviews WHERE seller_tenant = v_me AND status = 'VISIBLE' AND created_at >= v_since GROUP BY 1) t), '[]'::jsonb),
    'recent_reviews', coalesce((SELECT jsonb_agg(jsonb_build_object('review_id', r.id, 'overall', r.r_overall, 'comment', r.comment, 'reply', r.reply, 'at', r.created_at) ORDER BY r.created_at DESC)
        FROM (SELECT * FROM market_reviews WHERE seller_tenant = v_me AND status = 'VISIBLE' ORDER BY created_at DESC LIMIT 20) r), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION market_log_view(p_seller_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM market_seller_profiles WHERE public_id = p_seller_id AND is_public AND status = 'ACTIVE') THEN RAISE EXCEPTION 'This shop is not available.' USING ERRCODE = 'P0404'; END IF;
  IF NOT EXISTS (SELECT 1 FROM market_views WHERE buyer_id = v_buyer AND seller_public_id = p_seller_id AND viewed_at > now() - interval '1 hour') THEN
    INSERT INTO market_views (buyer_id, seller_public_id) VALUES (v_buyer, p_seller_id); END IF;
  RETURN jsonb_build_object('ok', true);
END $$;

-- My Shopping Insights: private to the signed-in shopper, built only from COMPLETED orders (what was actually received).
CREATE OR REPLACE FUNCTION market_my_insights(p_from date DEFAULT NULL, p_to date DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_buyer uuid := _mkt_buyer(); v_from date := coalesce(p_from, date_trunc('month', _mkt_today())::date); v_to date := coalesce(p_to, _mkt_today());
        v_spend numeric; v_orders integer; v_lines integer; v_rep integer; v_prev jsonb;
BEGIN
  IF v_from > v_to THEN RAISE EXCEPTION 'The start date is after the end date.' USING ERRCODE = '22023'; END IF;
  IF v_to - v_from > 800 THEN RAISE EXCEPTION 'Choose a period of up to about two years.' USING ERRCODE = '22023'; END IF;
  SELECT coalesce(sum(goods_total + CASE WHEN fee_known THEN coalesce(delivery_fee, 0) ELSE 0 END), 0), count(*) INTO v_spend, v_orders
    FROM market_orders WHERE buyer_id = v_buyer AND status = 'COMPLETED' AND (completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to;
  SELECT count(*), count(*) FILTER (WHERE EXISTS (SELECT 1 FROM market_order_lines l2 JOIN market_orders o2 ON o2.id = l2.order_id
        WHERE o2.buyer_id = v_buyer AND o2.status = 'COMPLETED' AND l2.product_key = l.product_key AND o2.completed_at < o.completed_at)) INTO v_lines, v_rep
    FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id
   WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED' AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to;
  RETURN jsonb_build_object('ok', true, 'from', v_from, 'to', v_to,
    'total_spend', v_spend, 'completed_orders', v_orders, 'average_order_value', CASE WHEN v_orders = 0 THEN NULL ELSE round(v_spend / v_orders, 2) END,
    'repeat_purchase_rate', CASE WHEN v_lines = 0 THEN NULL ELSE round(100.0 * v_rep / v_lines) END,
    'top_category', (SELECT jsonb_build_object('slug', t.category, 'name', (SELECT name FROM market_categories WHERE slug = t.category), 'spend', t.s) FROM (
        SELECT l.category, sum(l.line_total) AS s FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED'
           AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to GROUP BY 1 ORDER BY 2 DESC LIMIT 1) t),
    'by_category', coalesce((SELECT jsonb_agg(jsonb_build_object('slug', t.category, 'name', (SELECT name FROM market_categories WHERE slug = t.category), 'spend', t.s) ORDER BY t.s DESC) FROM (
        SELECT l.category, sum(l.line_total) AS s FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED'
           AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to GROUP BY 1) t), '[]'::jsonb),
    'by_month', coalesce((SELECT jsonb_agg(jsonb_build_object('month', t.m, 'spend', t.s, 'orders', t.n) ORDER BY t.m) FROM (
        SELECT to_char(completed_at AT TIME ZONE 'Africa/Nairobi', 'YYYY-MM') AS m, sum(goods_total + CASE WHEN fee_known THEN coalesce(delivery_fee, 0) ELSE 0 END) AS s, count(*) AS n FROM market_orders
         WHERE buyer_id = v_buyer AND status = 'COMPLETED' AND (completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to GROUP BY 1) t), '[]'::jsonb),
    'frequent_products', coalesce((SELECT jsonb_agg(jsonb_build_object('title', t.title, 'times', t.n, 'qty', t.q, 'avg_interval_days', t.gap) ORDER BY t.n DESC, t.title) FROM (
        SELECT max(l.title) AS title, count(DISTINCT o.id) AS n, sum(l.qty) AS q,
               (SELECT round(avg(d)::numeric, 1) FROM (SELECT extract(epoch FROM (o3.completed_at - lag(o3.completed_at) OVER (ORDER BY o3.completed_at))) / 86400 AS d FROM market_order_lines l3 JOIN market_orders o3 ON o3.id = l3.order_id
                  WHERE o3.buyer_id = v_buyer AND o3.status = 'COMPLETED' AND l3.product_key = l.product_key) g WHERE d IS NOT NULL) AS gap
          FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED' AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to
         GROUP BY l.product_key HAVING count(DISTINCT o.id) >= 2 ORDER BY 2 DESC LIMIT 5) t), '[]'::jsonb),
    'most_purchased_from', coalesce((SELECT jsonb_agg(jsonb_build_object('seller_id', t.sid, 'name', t.nm, 'spend', t.s, 'orders', t.n) ORDER BY t.s DESC) FROM (
        SELECT seller_public_id AS sid, max(seller_name) AS nm, sum(goods_total) AS s, count(*) AS n FROM market_orders WHERE buyer_id = v_buyer AND status = 'COMPLETED'
           AND (completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to GROUP BY 1 ORDER BY 3 DESC LIMIT 5) t), '[]'::jsonb),
    'most_visited_shops', coalesce((SELECT jsonb_agg(jsonb_build_object('seller_id', t.sid, 'name', t.nm, 'visits', t.n) ORDER BY t.n DESC) FROM (
        SELECT v.seller_public_id AS sid, p.display_name AS nm, count(*) AS n FROM market_views v JOIN market_seller_profiles p ON p.public_id = v.seller_public_id
         WHERE v.buyer_id = v_buyer AND (v.viewed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to GROUP BY 1, 2 ORDER BY 3 DESC LIMIT 5) t), '[]'::jsonb),
    'price_movement', coalesce((SELECT jsonb_agg(jsonb_build_object('title', t.title, 'first_price', t.first_p, 'last_price', t.last_p, 'change_percent', round(100.0 * (t.last_p - t.first_p) / nullif(t.first_p, 0), 1)) ORDER BY t.title) FROM (
        SELECT max(l.title) AS title, (array_agg(l.unit_price ORDER BY o.completed_at ASC))[1] AS first_p, (array_agg(l.unit_price ORDER BY o.completed_at DESC))[1] AS last_p
          FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED' AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to
         GROUP BY l.product_key HAVING count(*) >= 2) t), '[]'::jsonb),
    'discount_savings', (SELECT coalesce(sum((l.original_price - l.unit_price) * l.qty), 0) FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id
        WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED' AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to),
    'estimated_savings', (SELECT coalesce(sum(greatest(l.alt_avg_price - l.unit_price, 0) * l.qty), 0) FROM market_order_lines l JOIN market_orders o ON o.id = l.order_id
        WHERE o.buyer_id = v_buyer AND o.status = 'COMPLETED' AND l.alt_avg_price IS NOT NULL AND (o.completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to),
    'estimated_savings_note', 'An estimate: the average price other shops charged for the same product (same pack) at the time you ordered. It is not money you received.',
    'fulfilment', coalesce((SELECT jsonb_object_agg(f, n) FROM (SELECT fulfilment AS f, count(*) AS n FROM market_orders WHERE buyer_id = v_buyer AND status = 'COMPLETED'
        AND (completed_at AT TIME ZONE 'Africa/Nairobi')::date BETWEEN v_from AND v_to GROUP BY 1) t), '{}'::jsonb));
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['market_submit_review(uuid,jsonb,text,jsonb)', 'market_seller_reply_review(uuid,text)', 'market_report_price(uuid,uuid,numeric,text)', 'market_seller_dashboard(integer)',
                           'market_log_view(uuid)', 'market_my_insights(date,date)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
  REVOKE ALL ON FUNCTION market_set_review_status(uuid, text) FROM PUBLIC, anon, authenticated;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN GRANT EXECUTE ON FUNCTION market_set_review_status(uuid, text) TO service_role; END IF;
END $$;
