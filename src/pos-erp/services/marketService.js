// src/pos-erp/services/marketService.js
//
// Umova Market (seller side, inside My Business): the ONLY place this app talks to the market_* database functions
// (schema/phase63_market_*.sql). Thin calls: who may do what, stock, prices and retries are enforced in the database,
// so nothing here is trusted for security. Errors are thrown raw; screens turn them into words with mapMarketError.
// The shop's tenant comes from the signed-in session on the server: no screen ever sends a tenant id.

import { posSupabase as supabase } from './posSupabaseClient';

async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data;
}
const orNull = (v) => (v === '' || v === undefined ? null : v);

export const marketService = {
  // shop settings
  myProfile: () => rpc('market_my_profile'),
  saveProfile: (f) => rpc('market_save_profile', {
    p_display_name: f.displayName, p_description: orNull(f.description), p_logo_url: orNull(f.logoUrl), p_business_type: f.businessType || 'Shop',
    p_county: orNull(f.county), p_town: orNull(f.town), p_estate: orNull(f.estate), p_latitude: orNull(f.latitude), p_longitude: orNull(f.longitude), p_share_pin: !!f.sharePin,
    p_opening_hours: f.openingHours || {}, p_phone: orNull(f.phone), p_show_phone: !!f.showPhone, p_collection_enabled: !!f.collectionEnabled, p_collection_note: orNull(f.collectionNote),
    p_delivery_enabled: !!f.deliveryEnabled, p_delivery_fee: orNull(f.deliveryFee), p_delivery_note: orNull(f.deliveryNote), p_is_public: !!f.isPublic,
  }),
  // products on the market
  categories: () => rpc('market_categories'),
  myListings: () => rpc('market_my_listings'),
  publish: (f) => rpc('market_publish_listing', {
    p_product_id: f.productId, p_category: f.category, p_title: orNull(f.title), p_brand: orNull(f.brand), p_pack_size: orNull(f.packSize), p_unit_label: orNull(f.unitLabel),
    p_description: orNull(f.description), p_image_url: orNull(f.imageUrl), p_product_key: orNull(f.productKey), p_min_qty: f.minQty || 1,
  }),
  setPublished: (listingId, published) => rpc('market_set_listing_published', { p_listing_id: listingId, p_published: !!published }),
  setTiers: (listingId, tiers) => rpc('market_set_tiers', { p_listing_id: listingId, p_tiers: tiers }),
  syncPrices: () => rpc('market_sync_prices'),
  // orders from shoppers
  orders: (status = null) => rpc('market_seller_orders', { p_status: status, p_limit: 100, p_offset: 0 }),
  orderAction: (orderId, action, note = null) => rpc('market_seller_order_action', { p_order_id: orderId, p_action: action, p_note: orNull(note) }),
  // reviews and the shop's own numbers
  dashboard: (days = 90) => rpc('market_seller_dashboard', { p_days: days }),
  replyReview: (reviewId, text) => rpc('market_seller_reply_review', { p_review_id: reviewId, p_text: text }),
};
