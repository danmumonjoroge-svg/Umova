// Talks to the Umova Market RPCs (integration/sql). Every call goes through an allow-listed function; no table is read directly.
import { createClient } from '@supabase/supabase-js';

export function createSupabaseAdapter(url, key) {
  const sb = createClient(url, key);
  const rpc = async (fn, args = {}) => {
    const { data, error } = await sb.rpc(fn, args);
    if (error) { const e = new Error(error.message); e.code = error.code; throw e; }
    return data;
  };
  const clean = (o) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined && v !== ''));
  return {
    mode: 'supabase',
    categories: () => rpc('market_categories'),
    businessTypes: () => rpc('market_business_types'),
    places: (q) => rpc('market_find_places', clean({ p_q: q })),
    search: (f = {}) => rpc('market_search', clean({
      p_q: f.q, p_category: f.category, p_business_type: f.businessType, p_min_price: f.minPrice, p_max_price: f.maxPrice, p_min_rating: f.minRating,
      p_shop: f.shop, p_purchase_type: f.purchaseType || 'ANY', p_lat: f.lat, p_lng: f.lng, p_radius_km: f.radiusKm, p_sort: f.sort || 'RELEVANCE',
      p_limit: f.limit || 24, p_offset: f.offset || 0 })),
    listing: (id, loc = {}) => rpc('market_listing_detail', clean({ p_listing_id: id, p_lat: loc.lat, p_lng: loc.lng })),
    seller: (id, loc = {}) => rpc('market_seller', clean({ p_seller_id: id, p_lat: loc.lat, p_lng: loc.lng })),
    sellerListings: (id, f = {}) => rpc('market_seller_listings', clean({ p_seller_id: id, p_q: f.q, p_category: f.category, p_sort: f.sort })),
    sellerReviews: (id) => rpc('market_seller_reviews', { p_seller_id: id }),
    nearby: (loc, radius = 10) => rpc('market_nearby_sellers', { p_lat: loc.lat, p_lng: loc.lng, p_radius_km: radius }),
    offers: (items, loc = {}) => rpc('market_offers_for_keys', clean({ p_items: items, p_lat: loc.lat, p_lng: loc.lng })),
    validate: (lines) => rpc('market_validate_basket', { p_lines: lines }),
    checkout: (c) => rpc('market_checkout', clean({ p_client_reference: c.reference, p_lines: c.lines, p_fulfilment: c.fulfilment, p_buyer_name: c.name, p_buyer_phone: c.phone, p_note: c.note, p_expected_total: c.expectedTotal })),
    myOrders: () => rpc('market_my_orders'),
    orderAction: (id, action, note) => rpc('market_buyer_order_action', clean({ p_order_id: id, p_action: action, p_note: note })),
    review: (orderId, ratings, comment, products) => rpc('market_submit_review', clean({ p_order_id: orderId, p_ratings: ratings, p_comment: comment, p_products: products })),
    reportPrice: (orderId, listingId, charged, note) => rpc('market_report_price', { p_order_id: orderId, p_listing_id: listingId, p_charged: charged, p_note: note }),
    findTransporters: (sellerId, opts = {}) => rpc('market_find_transporters', clean({ p_seller_id: sellerId, p_radius_km: opts.radiusKm, p_vehicle: opts.vehicle })),
    rateTransporter: (orderId, rating, comment) => rpc('market_rate_transporter', clean({ p_order_id: orderId, p_rating: rating, p_comment: comment })),
    reportDeliveryProblem: (orderId, kind, note) => rpc('market_report_delivery_problem', { p_order_id: orderId, p_kind: kind, p_note: note }),
    transporterApply: (t) => rpc('market_transporter_apply', clean({ p_name: t.name, p_phone: t.phone, p_vehicle_type: t.vehicleType, p_vehicle_reg: t.vehicleReg, p_load_kg: t.loadKg, p_base_town: t.baseTown, p_areas: t.areas, p_lat: t.lat, p_lng: t.lng })),
    myTransporter: () => rpc('market_my_transporter'),
    logView: (sellerId) => rpc('market_log_view', { p_seller_id: sellerId }).catch(() => null),
    insights: (from, to) => rpc('market_my_insights', clean({ p_from: from, p_to: to })),
    signIn: (email) => sb.auth.signInWithOtp({ email }),
    signOut: () => sb.auth.signOut(),
    user: async () => (await sb.auth.getUser()).data.user,
  };
}
