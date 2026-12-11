// In-memory stand-in that mirrors the RPC shapes, seeded with the data shown in the design photo. For demos and tests only: nothing is saved.
import { DEMO } from './demoData.js';

const rating = (s) => ({ avg: s.rating, count: s.reviews });
const dist = (s, loc) => {
  if (!loc || loc.lat == null) return null;
  const R = 6371, rad = (x) => (x * Math.PI) / 180, dLat = rad(s.lat - loc.lat), dLng = rad(s.lng - loc.lng);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(rad(loc.lat)) * Math.cos(rad(s.lat)) * Math.sin(dLng / 2) ** 2;
  return Math.round(2 * R * Math.asin(Math.sqrt(a)) * 2) / 2;
};
const unit = (l, qty) => { const t = (l.tiers || []).filter((x) => qty >= x.min_qty).sort((a, b) => a.unit_price - b.unit_price)[0]; return t ? Math.min(l.price, t.unit_price) : l.price; };

export function createDemoAdapter() {
  const sellers = Object.fromEntries(DEMO.sellers.map((s) => [s.id, s]));
  const listings = DEMO.listings;
  const card = (l, loc) => {
    const s = sellers[l.seller];
    return { listing_id: l.id, title: l.title, brand: l.brand, pack_size: l.pack, unit: 'pack', category: l.category, product_key: l.key, min_qty: 1, price: l.price,
      bulk: l.tiers?.[0] || null, price_updated_at: new Date(Date.now() - l.ageMin * 60000).toISOString(), best: l.best,
      seller: { id: s.id, name: s.name, business_type: s.type, town: s.town, rating: rating(s), collection: s.collection, delivery: s.delivery },
      distance_km: dist(s, loc), distance_kind: loc?.lat != null ? 'STRAIGHT_LINE' : null };
  };
  let orders = [];
  const delay = (v) => new Promise((r) => setTimeout(() => r(v), 40));
  return {
    mode: 'demo',
    categories: () => delay(DEMO.categories.map((c) => ({ ...c, count: listings.filter((l) => l.category === c.slug).length }))),
    businessTypes: () => delay([...new Set(DEMO.sellers.map((s) => s.type))]),
    places: (q) => delay(DEMO.places.filter((p) => !q || p.name.toLowerCase().includes(q.toLowerCase()))),
    search: (f = {}) => {
      const words = (f.q || '').toLowerCase().split(/\s+/).filter(Boolean);
      let r = listings.filter((l) => {
        const s = sellers[l.seller], hay = `${l.title} ${l.brand} ${s.name}`.toLowerCase();
        return words.every((w) => hay.includes(w)) && (!f.category || l.category === f.category) && (!f.businessType || s.type === f.businessType)
          && (f.minPrice == null || l.price >= f.minPrice) && (f.maxPrice == null || l.price <= f.maxPrice) && (!f.minRating || s.rating >= f.minRating)
          && (!f.shop || s.name.toLowerCase().includes(f.shop.toLowerCase()))
          && (!f.radiusKm || f.lat == null || dist(s, f) <= f.radiusKm)
          && (f.purchaseType !== 'BULK' || (l.tiers || []).length > 0);
      }).map((l) => card(l, f));
      const by = { PRICE_ASC: (a, b) => a.price - b.price, PRICE_DESC: (a, b) => b.price - a.price, RATING: (a, b) => b.seller.rating.avg - a.seller.rating.avg, DISTANCE: (a, b) => (a.distance_km ?? 1e9) - (b.distance_km ?? 1e9) };
      if (by[f.sort]) r.sort(by[f.sort]);
      return delay({ ok: true, total: r.length, items: r.slice(f.offset || 0, (f.offset || 0) + (f.limit || 24)) });
    },
    listing: (id, loc) => { const l = listings.find((x) => x.id === id); if (!l) return Promise.reject(Object.assign(new Error('Not found'), { code: 'P0404' }));
      return delay({ ...card(l, loc), tiers: l.tiers || [], also_sold_by: listings.filter((x) => x.key === l.key && x.id !== l.id).map((x) => card(x, loc)) }); },
    seller: (id, loc) => { const s = sellers[id]; return s ? delay({ id: s.id, name: s.name, business_type: s.type, town: s.town, rating: rating(s), collection: s.collection, delivery: s.delivery, delivery_fee: s.fee, distance_km: dist(s, loc) }) : Promise.reject(Object.assign(new Error('Not found'), { code: 'P0404' })); },
    sellerListings: (id) => delay({ ok: true, items: listings.filter((l) => l.seller === id).map((l) => card(l)) }),
    sellerReviews: () => delay({ ok: true, items: DEMO.reviews }),
    nearby: (loc) => delay(DEMO.sellers.map((s) => ({ id: s.id, name: s.name, town: s.town, business_type: s.type, distance_km: dist(s, loc), rating: rating(s) }))),
    offers: (items, loc) => {
      const out = {};
      for (const it of items) out[it.key] = listings.filter((l) => l.key === it.key).map((l) => { const s = sellers[l.seller], p = unit(l, it.qty);
        return { listing_id: l.id, title: l.title, seller_id: s.id, seller_name: s.name, town: s.town, unit_price: p, qty: it.qty, line_total: p * it.qty, rating: rating(s),
          distance_km: dist(s, loc), collection: s.collection, delivery: s.delivery, delivery_fee: s.delivery ? s.fee : null }; }).sort((a, b) => a.line_total - b.line_total);
      return delay(out);
    },
    validate: (lines) => delay({ ok: true, lines }),
    checkout: (c) => {
      const dup = orders.find((o) => o.ref_in === c.reference); if (dup) return delay({ ...dup.result, duplicate: true });
      const by = {};
      for (const ln of c.lines) { const l = listings.find((x) => x.id === ln.listing_id); (by[l.seller] ||= []).push({ l, qty: ln.qty }); }
      const ref = 'MK-' + String(new Date().getFullYear()).slice(2) + String(new Date().getMonth() + 1).padStart(2, '0') + '-' + String(100000 + orders.length + 1);
      let goods = 0, known = 0, n = 0; const kids = [];
      for (const [sid, ls] of Object.entries(by)) { const s = sellers[sid], f = c.fulfilment[sid] || { method: 'COLLECTION' };
        const lines = ls.map(({ l, qty }) => ({ listing_id: l.id, title: l.title, qty, unit_price: unit(l, qty), original_price: l.price, line_total: unit(l, qty) * qty }));
        const g = lines.reduce((a, b) => a + b.line_total, 0), fee = f.method === 'SELLER_DELIVERY' ? (s.fee ?? null) : f.method === 'TRANSPORTER' ? null : 0;
        goods += g; known += g + (fee ?? 0); n++;
        kids.push({ order_id: `${ref}-${n}`, order_ref: `${ref}-${n}`, seller_id: sid, seller_name: s.name, status: 'PLACED', fulfilment: f.method, transporter: f.method === 'TRANSPORTER' ? (() => { const t = DEMO.transporters.find((x) => x.transporter_id === f.transporter_id); return t && { name: t.name, vehicle_type: t.vehicle_type, vehicle_reg: t.vehicle_reg, phone: '0711 000 111', responsible_for_goods: false, rated: false }; })() : null, goods_total: g, delivery_fee: fee, lines, created_at: new Date().toISOString() }); }
      const result = { ok: true, duplicate: false, checkout_ref: ref, goods_total: goods, known_total: known, orders: kids };
      orders.unshift({ ref_in: c.reference, result, items: { checkout_ref: ref, created_at: new Date().toISOString(), orders: kids } });
      return delay(result);
    },
    myOrders: () => delay({ ok: true, items: orders.map((o) => o.items) }),
    orderAction: (id, action) => { for (const o of orders) for (const k of o.items.orders) if (k.order_id === id) k.status = action === 'CANCEL' ? 'CANCELLED' : 'COMPLETED'; return delay({ ok: true }); },
    findTransporters: (sellerId) => delay({ ok: true, items: DEMO.transporters.filter((t) => t.near.includes(sellerId)).map(({ near, ...t }) => t) }),
    rateTransporter: () => delay({ ok: true }), reportDeliveryProblem: () => delay({ ok: true }),
    transporterApply: () => delay({ ok: true, status: 'PENDING' }), myTransporter: () => delay({ ok: true, exists: false }),
    review: () => delay({ ok: true }), reportPrice: () => delay({ ok: true }), logView: () => delay(null),
    insights: (from, to) => delay(to && new Date(to) < new Date(Date.now() - 20 * 864e5) ? { ...DEMO.insights, total_spend: 16470 } : DEMO.insights),
    signIn: () => Promise.resolve({}), signOut: () => Promise.resolve(), user: () => Promise.resolve({ id: 'demo', email: 'demo@umova.market', name: 'John Doe' }),
  };
}
