// src/pos-erp/services/networkService.js
//
// My Business Network: the ONLY place the app talks to the network_* database functions (schema/phase36_network.sql).
// Every function here is a thin call. All rules (who may do what, stock, prices, retries) are enforced in the database,
// so nothing in this file is trusted for security. Errors are thrown as the raw error; screens turn them into words
// with mapNetworkError (utils/networkHelpers.js).
//
// Why no direct table access: the network_* tables are locked (no policies, no grants). Only these functions work.

import { posSupabase as supabase } from './posSupabaseClient';

async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data;
}

export const networkService = {
  // Find Stock (buyer)
  // Filters run on the server (brand, supplier, shared product, global category, in stock, can order now), so paging is always correct.
  search: ({ query = null, category = null, sort = 'relevance', limit = 30, offset = 0, brandId = null, supplier = null,
             inStockOnly = false, orderableOnly = false, networkProductId = null, networkCategoryId = null, quantity = null } = {}) =>
    rpc('network_search_offers', {
      p_query: query || null, p_category: category || null, p_sort: sort, p_limit: limit, p_offset: offset,
      p_brand_id: brandId || null, p_supplier: supplier || null, p_in_stock_only: !!inStockOnly, p_orderable_only: !!orderableOnly,
      p_network_product_id: networkProductId || null, p_network_category_id: networkCategoryId || null,
      p_quantity: quantity > 0 ? Number(quantity) : null,   // price, total and per-unit cost are worked out by the server at this quantity
    }),
  // The price of ONE offer at a quantity (order sheet) and 2 to 4 offers side by side. The server decides every number and every "best" mark.
  quote: (offerId, quantity) => rpc('network_quote_offer', { p_offer_id: offerId, p_quantity: Number(quantity) }),
  compareOffers: (offerIds, quantity = null) => rpc('network_compare_offers', { p_offer_ids: offerIds, p_quantity: quantity > 0 ? Number(quantity) : null }),
  priceHistory: ({ networkProductId = null, offerId = null, months = 24 } = {}) =>
    rpc('network_price_history', { p_network_product_id: networkProductId, p_offer_id: offerId, p_months: months }),
  categories: () => rpc('network_offer_categories'),
  brands: () => rpc('network_offer_brands'),
  suppliers: () => rpc('network_offer_suppliers'),

  // Shared catalogue (identity of a product, the same for every seller)
  catalogueLookups: () => rpc('network_catalogue_lookups'),
  searchProducts: ({ query = null, categoryId = null, brandId = null, limit = 20, offset = 0 } = {}) =>
    rpc('network_search_products', { p_query: query || null, p_category_id: categoryId || null, p_brand_id: brandId || null, p_limit: limit, p_offset: offset }),
  getProduct: (id) => rpc('network_get_product', { p_id: id }),
  matchBarcode: (barcode) => rpc('network_match_barcode', { p_barcode: barcode }),
  proposeProduct: (clientRef, p) => rpc('network_propose_product', {
    p_client_reference: clientRef, p_name: p.name, p_brand_name: p.brand || null, p_variant: p.variant || null,
    p_net_content_qty: p.sizeQty === '' || p.sizeQty == null ? null : Number(p.sizeQty), p_net_content_unit: p.sizeQty === '' || p.sizeQty == null ? null : p.sizeUnit || null,
    p_pack_type: p.packType || 'UNIT', p_units_per_pack: Number(p.unitsPerPack) || 1, p_category_id: p.categoryId || null,
    p_barcode: p.barcode || null, p_description: p.description || null, p_image_url: null,
  }),
  requestProductChange: (productId, changes, reason = null) => rpc('network_request_product_change', { p_product_id: productId, p_changes: changes, p_reason: reason }),
  linkOffer: (offerId, networkProductId) => rpc('network_link_offer_product', { p_offer_id: offerId, p_network_product_id: networkProductId || null }),
  unlinkedOffers: () => rpc('network_unlinked_offers'),

  // Publish (supplier)
  myOffers: () => rpc('network_my_offers'),
  publishOffer: (o) => rpc('network_publish_offer', {
    p_product_id: o.productId, p_price_mode: o.priceMode, p_network_price: o.priceMode === 'SHOW' ? Number(o.price) : null,
    p_min_order_qty: Number(o.minQty) || 1, p_show_stock: !!o.showStock, p_accept_new_buyers: !!o.acceptNewBuyers,
    p_delivery_areas: o.areas || [], p_delivery_days: o.days === '' || o.days == null ? null : Number(o.days),
    p_delivery_fee: Number(o.fee) || 0, p_notes: o.notes || null, p_network_product_id: o.networkProductId || null,
    p_price_breaks: o.priceBreaks === undefined ? null : o.priceBreaks,   // undefined keeps the stored breaks; [] removes them
  }),
  setPriceBreaks: (offerId, tiers) => rpc('network_set_offer_price_breaks', { p_offer_id: offerId, p_tiers: tiers }),
  setOfferTerms: (offerId, t) => rpc('network_set_offer_terms', {
    p_offer_id: offerId, p_order_multiple: t.orderMultiple === '' || t.orderMultiple == null ? null : Number(t.orderMultiple),
    p_valid_from: t.validFrom || null, p_valid_until: t.validUntil || null, p_delivery_terms: t.deliveryTerms || null,
    p_units_per_sell_unit: t.unitsPerSellUnit === '' || t.unitsPerSellUnit == null ? null : Number(t.unitsPerSellUnit),
  }),
  setOfferStatus: (offerId, status) => rpc('network_set_offer_status', { p_offer_id: offerId, p_status: status }),
  setBuyerPrice: (offerId, buyerTenant, price) => rpc('network_set_buyer_price', { p_offer_id: offerId, p_buyer_tenant: buyerTenant, p_price: price }),

  // My business profile, places and verification (phase57). Verification and participation are NOT parameters: only an administrator can change them.
  myProfile: () => rpc('network_my_profile'),
  saveProfile: (p) => rpc('network_save_my_profile', {
    p_display_name: p.displayName ?? null, p_description: p.description ?? null, p_logo_url: p.logoUrl ?? null,
    p_business_types: p.businessTypes ?? null, p_trade_roles: p.tradeRoles ?? null, p_public_listing: p.publicListing ?? null,
    p_contact_visibility: p.contactVisibility ?? null, p_opening_hours: p.openingHours ?? null,   // null keeps what is stored
  }),
  supplierProfile: (tenantId) => rpc('network_supplier_profile', { p_tenant: tenantId }),   // what OTHER businesses see: no coordinates, no address words
  myLocations: () => rpc('network_my_locations'),
  saveLocation: (l) => rpc('network_save_location', {
    p_id: l.id || null, p_label: l.label, p_latitude: l.latitude, p_longitude: l.longitude, p_address_text: l.addressText || null,
    p_county: l.county || null, p_town: l.town || null, p_is_default: l.isDefault ?? null, p_is_dispatch_point: l.isDispatchPoint ?? null,
    p_geocode_source: l.geocodeSource || 'PIN',
    // 0016: estate/market/street, landmark, how sure the GPS was (metres, internal) and whether the owner confirmed the pin on the map
    p_area_text: l.areaText || null, p_landmark: l.landmark || null, p_gps_accuracy_m: l.gpsAccuracyM ?? null, p_pin_confirmed: l.pinConfirmed ?? null,
  }),
  locationStatus: () => rpc('network_location_status'),
  removeLocation: (id) => rpc('network_remove_location', { p_id: id }),
  myVerification: () => rpc('network_my_verification'),
  submitVerification: (documents, note = null) => rpc('network_submit_verification', { p_documents: documents, p_note: note || null }),
  withdrawVerification: () => rpc('network_withdraw_verification'),

  // Delivery (phase59). The server prices delivery; the app only asks. A seller sets two choices and the weight and size of one unit of an offer.
  myDeliverySettings: () => rpc('network_my_delivery_settings'),
  saveDeliverySettings: ({ collectionAllowed, freeDeliveryThreshold }) => rpc('network_set_delivery_settings', {
    p_collection_allowed: collectionAllowed ?? null, p_free_delivery_threshold: freeDeliveryThreshold ?? null,   // null = platform default / no free delivery
  }),
  offerLoad: (offerId) => rpc('network_offer_load', { p_offer_id: offerId }),
  setOfferLoad: (offerId, weightKg, volumeM3) => rpc('network_set_offer_load', { p_offer_id: offerId, p_weight_kg: weightKg ?? null, p_volume_m3: volumeM3 ?? null }),
  // The buyer-side quote is wired into checkout in the next phase; these two are ready and tested but no screen uses them yet.
  quoteDelivery: ({ lines, method = 'DELIVERY', destLocationId = null, lat = null, lng = null, county = null, town = null }) => rpc('network_quote_delivery', {
    p_lines: lines.map((l) => ({ offer_id: l.offerId, qty: Number(l.qty) })), p_method: method, p_dest_location_id: destLocationId,
    p_dest_lat: lat, p_dest_lng: lng, p_dest_county: county, p_dest_town: town,
  }),
  deliveryQuote: (quoteId) => rpc('network_get_delivery_quote', { p_quote_id: quoteId }),

  // Connections
  connections: () => rpc('network_my_connections'),
  requestConnection: (tenantId, message) => rpc('network_request_connection', { p_target_tenant: tenantId, p_message: message || null }),
  respondConnection: (id, accept) => rpc('network_respond_connection', { p_connection_id: id, p_accept: !!accept }),

  // Orders
  submitOrder: ({ clientRef, lines, method, address, note, expectedTotal }) => rpc('network_submit_order', {
    p_client_reference: clientRef, p_lines: lines, p_delivery_method: method, p_delivery_address: address || null,
    p_note: note || null, p_expected_total: expectedTotal ?? null,
  }),
  // A delivery order with the platform's delivery quote on it (phase60). The server checks the quote is the buyer's, unexpired, unused and for exactly these lines.
  submitQuotedOrder: ({ clientRef, lines, quoteId, address, note, expectedTotal }) => rpc('network_submit_order_quoted', {
    p_client_reference: clientRef, p_lines: lines, p_delivery_quote_id: quoteId, p_delivery_address: address || null, p_note: note || null, p_expected_total: expectedTotal ?? null,
  }),
  orderDelivery: (orderId) => rpc('network_order_delivery_view', { p_order_id: orderId }),   // how delivery was priced on an order; each side sees its own view
  // Trips (phase61): after the goods are marked as sent, the supplier records the vehicle and driver and moves the trip forward. Both sides read.
  orderShipments: (orderId) => rpc('network_order_shipments', { p_order_id: orderId }),
  // Order on a map (0015): which of my places this order leaves from (supplier) or arrives at (buyer); the other side's pin shows only while the order is live.
  orderMap: (orderId) => rpc('network_order_map', { p_order_id: orderId }),
  setOrderPlace: (orderId, side, locationId) => rpc('network_set_order_place', { p_order_id: orderId, p_side: side, p_location_id: locationId || null }),
  addShipment: ({ orderId, clientRef, vehicle, driverName, driverPhone, expectedDate, note }) => rpc('network_add_shipment', {
    p_order_id: orderId, p_client_reference: clientRef, p_vehicle: vehicle, p_driver_name: driverName || null, p_driver_phone: driverPhone || null,
    p_expected_date: expectedDate || null, p_note: note || null,
  }),
  updateShipment: (shipmentId, status, note = null) => rpc('network_update_shipment', { p_shipment_id: shipmentId, p_status: status, p_note: note || null }),
  // Receipt and problems (phase62): the buyer records what arrived (optionally naming the trip); both sides can talk while a problem is open; the buyer closes it.
  receiveOrder: ({ orderId, clientRef, lines = null, note = null, shipmentId = null }) => rpc('network_receive_order', {
    p_order_id: orderId, p_client_reference: clientRef, p_lines: lines, p_note: note || null, p_shipment_id: shipmentId || null,
  }),
  orderDispute: (orderId) => rpc('network_order_dispute', { p_order_id: orderId }),
  disputeSay: (orderId, clientRef, message) => rpc('network_dispute_say', { p_order_id: orderId, p_client_reference: clientRef, p_message: message }),
  disputeResolve: (orderId, clientRef, note) => rpc('network_dispute_resolve', { p_order_id: orderId, p_client_reference: clientRef, p_note: note }),
  myOrders: (side, status = null) => rpc('network_my_orders', { p_side: side, p_status: status }),
  getOrder: (id) => rpc('network_get_order', { p_order_id: id }),
  confirm: (orderId, clientRef, lines = null, note = null) => rpc('network_confirm_order', { p_order_id: orderId, p_client_reference: clientRef, p_lines: lines, p_note: note }),
  reject: (orderId, reason) => rpc('network_reject_order', { p_order_id: orderId, p_reason: reason }),
  markPreparing: (orderId) => rpc('network_mark_preparing', { p_order_id: orderId }),
  dispatch: (orderId, clientRef, lines = null, note = null) => rpc('network_dispatch_order', { p_order_id: orderId, p_client_reference: clientRef, p_lines: lines, p_note: note }),
  cancel: (orderId, side, reason = null) => rpc('network_cancel_order', { p_order_id: orderId, p_side: side, p_reason: reason }),
  dispute: (orderId, reason) => rpc('network_dispute_order', { p_order_id: orderId, p_reason: reason }),
};
