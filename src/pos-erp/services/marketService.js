// src/pos-erp/services/marketService.js
//
// Umova Market (seller side, inside My Business): the ONLY place this app talks to the market_* database functions
// (schema/phase63_market_*.sql). Thin calls: who may do what, stock, prices and retries are enforced in the database,
// so nothing here is trusted for security. Errors are thrown raw; screens turn them into words with mapMarketError.
// The shop's tenant comes from the signed-in session on the server: no screen ever sends a tenant id.

import { posSupabase as supabase } from './posSupabaseClient';

// a random file name for an uploaded picture. `window.crypto.randomUUID` only exists on https pages, so fall back to random bytes (the app's lint rules do not know `globalThis`)
export function randomFileId() {
  const c = typeof window !== 'undefined' ? window.crypto : undefined;
  if (c && typeof c.randomUUID === 'function') return c.randomUUID();
  const b = new Uint8Array(16);
  if (c && c.getRandomValues) c.getRandomValues(b); else for (let i = 0; i < b.length; i += 1) b[i] = Math.floor(Math.random() * 256);
  return Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
}


async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data;
}
const orNull = (v) => (v === '' || v === undefined ? null : v);

export const PHOTO_TYPES = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };
export const PHOTO_MAX_BYTES = 2 * 1024 * 1024;

export const marketService = {
  // other places of the shop on the market (typed once in My Business Profile > My places; here only chosen)
  myPlaces: () => rpc('market_my_places'),
  setPlace: (id, p) => rpc('market_set_place', { p_location_id: id, p_kind: p.kind, p_public: !!p.is_public, p_share_pin: !!p.share_pin, p_note: orNull((p.note || '').trim()) }),
  // maps: where the shopper wants the goods, where my delivery is, and sharing my vehicle's location (only while the goods are on the way)
  orderMap: (orderId) => rpc('market_seller_order_map', { p_order_id: orderId }),
  shareLocation: (orderId, lat, lng, accuracy) => rpc('market_share_location', { p_order_id: orderId, p_lat: lat, p_lng: lng, p_accuracy_m: orNull(accuracy) }),
  stopSharing: (orderId) => rpc('market_stop_sharing_location', { p_order_id: orderId }),
  // product photo: the file goes to the shop's own folder in the public 'market-images' bucket (the database allows nothing else), then the address is attached to the product
  async uploadPhoto(listingId, file) {
    const ext = PHOTO_TYPES[file?.type];
    if (!ext) throw Object.assign(new Error('Use a JPG, PNG or WebP picture.'), { code: '22023' });
    if (file.size > PHOTO_MAX_BYTES) throw Object.assign(new Error('That picture is too big. Use one under 2 MB.'), { code: '22023' });
    const prof = await rpc('market_my_profile');
    if (!prof?.exists) throw Object.assign(new Error('Set up your market shop first.'), { code: 'P0413' });
    const path = `${prof.public_id}/${randomFileId()}.${ext}`;
    const up = await supabase.storage.from('market-images').upload(path, file, { contentType: file.type, upsert: false, cacheControl: '31536000' });
    if (up.error) throw up.error;
    const { data } = supabase.storage.from('market-images').getPublicUrl(path);
    return rpc('market_set_listing_image', { p_listing_id: listingId, p_url: data.publicUrl });
  },
  removePhoto: (listingId) => rpc('market_set_listing_image', { p_listing_id: listingId, p_url: null }),

  // shop settings
  myProfile: () => rpc('market_my_profile'),
  // name, hours, phone, place and pin are NOT sent: they are read from My Business Profile (one place to edit)
  saveProfile: (f) => rpc('market_save_profile', {
    p_share_pin: !!f.sharePin, p_show_phone: !!f.showPhone, p_collection_note: orNull(f.collectionNote), p_estate: orNull(f.estate),
    p_delivery_enabled: !!f.deliveryEnabled, p_delivery_fee: orNull(f.deliveryFee), p_delivery_note: orNull(f.deliveryNote), p_is_public: !!f.isPublic,
  }),
  refreshProfile: () => rpc('market_refresh_profile'),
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
  // money: payments, the sale an order became, returns and refunds (schema phase63_market_19)
  orderMoney: (orderId) => rpc('market_order_money', { p_order_id: orderId }),
  recordPayment: (orderId, method, amount, reference) => rpc('market_record_order_payment', { p_order_id: orderId, p_method: method, p_amount: amount, p_reference: orNull((reference || '').trim()) }),
  suggestReceived: (orderId) => rpc('market_suggest_c2b', { p_order_id: orderId }),
  matchReceived: (orderId, c2bId, amount = null) => rpc('market_match_c2b', { p_order_id: orderId, p_c2b_id: c2bId, p_amount: amount }),
  retryPosting: (orderId) => rpc('market_retry_posting', { p_order_id: orderId }),
  returnItems: (orderId, lines, reason) => rpc('market_order_return', { p_order_id: orderId, p_lines: lines, p_reason: (reason || '').trim() }),
  confirmRefund: (refundId, reference) => rpc('market_confirm_refund_paid', { p_refund_row: refundId, p_reference: orNull((reference || '').trim()) }),
  moneyTodo: () => rpc('market_money_todo'),
  dashboard: (days = 90) => rpc('market_seller_dashboard', { p_days: days }),
  replyReview: (reviewId, text) => rpc('market_seller_reply_review', { p_review_id: reviewId, p_text: text }),
};
