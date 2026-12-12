// src/pos-erp/utils/marketHelpers.js
// Pure rules for the Umova Market seller screens (no I/O, so they are unit-tested). The database makes every real decision;
// these only decide what to SHOW: which buttons an order gets, how a status reads, and what to say when something fails.

export const ORDER_STATUS = {
  PLACED: { label: 'New: needs your answer', tone: 'warn' },
  ACCEPTED: { label: 'Accepted', tone: 'info' },
  PREPARING: { label: 'Preparing', tone: 'info' },
  READY: { label: 'Ready', tone: 'info' },
  DISPATCHED: { label: 'Out for delivery', tone: 'info' },
  COLLECTED: { label: 'Handed over', tone: 'good' },
  COMPLETED: { label: 'Completed', tone: 'good' },
  REJECTED: { label: 'Declined', tone: 'neutral' },
  CANCELLED: { label: 'Cancelled by shopper', tone: 'neutral' },
};
export const orderLabel = (s) => ORDER_STATUS[s]?.label || s;
export const orderTone = (s) => ORDER_STATUS[s]?.tone || 'neutral';

export const CHANNEL_LABEL = { COLLECTION: 'Shopper collects', SELLER_DELIVERY: 'You deliver', TRANSPORTER: "Shopper's own transporter" };
export const channelLabel = (c) => CHANNEL_LABEL[c] || c;

export const VEHICLE_LABEL = { BODA: 'Motorbike', TUKTUK: 'Tuk-tuk', CAR: 'Car', PICKUP: 'Pickup', VAN: 'Van', LORRY: 'Lorry' };

/** Buttons an order gets. Mirrors the database rules; the database still refuses anything else.
 *  Each is [action, label, kind] where kind is 'primary' | 'danger' | 'ghost'. Declining needs a reason. */
export function sellerActions(order) {
  const { status, fulfilment } = order || {};
  if (status === 'PLACED') return [['ACCEPT', 'Accept order', 'primary'], ['REJECT', 'Decline', 'danger']];
  if (status === 'ACCEPTED') return [['READY', 'Mark ready', 'primary'], ['PREPARE', 'Start preparing', 'ghost'], ['REJECT', 'Decline', 'danger']];
  if (status === 'PREPARING') return [['READY', 'Mark ready', 'primary']];
  if (status === 'READY') {
    if (fulfilment === 'SELLER_DELIVERY') return [['DISPATCH', 'Out for delivery', 'primary']];
    if (fulfilment === 'TRANSPORTER') return [['COLLECTED', 'Handed to transporter', 'primary']];
    return [['COLLECTED', 'Shopper collected', 'primary']];
  }
  return [];
}
export const needsReason = (action) => action === 'REJECT';

/** What the shop must remember at hand-over. After this the transporter, not the shop, is responsible for the goods. */
export const handoverHint = (order) => (order?.fulfilment === 'TRANSPORTER'
  ? 'Check the transporter\'s name and vehicle number below before you hand the goods over. After hand-over the transporter is responsible for them.' : null);

export const FILTERS = [
  { key: 'NEW', label: 'Needs answer', test: (o) => o.status === 'PLACED' },
  { key: 'OPEN', label: 'In progress', test: (o) => ['ACCEPTED', 'PREPARING', 'READY', 'DISPATCHED', 'COLLECTED'].includes(o.status) },
  { key: 'DONE', label: 'Finished', test: (o) => ['COMPLETED', 'REJECTED', 'CANCELLED'].includes(o.status) },
];

export const WHY_HIDDEN = {
  PAUSED: 'Paused by you', SHOP_NOT_PUBLIC: 'Your shop is not public yet', NO_PRICE: 'No selling price in My Items',
  PRODUCT_INACTIVE: 'The item is inactive in My Items', OUT_OF_STOCK: 'Out of stock',
};
export const whyHidden = (code) => WHY_HIDDEN[code] || null;

export const money = (n) => (n == null || n === '' || Number.isNaN(Number(n)) ? '—' : `KES ${Number(n).toLocaleString('en-KE', { maximumFractionDigits: 2 })}`);

/** A match key lets shoppers compare the SAME product across shops. Same words and pack = same key. */
export function suggestKey(title, packSize) {
  const k = `${title || ''} ${packSize || ''}`.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
  return k.slice(0, 60) || null;
}

/** Bulk price rows typed by the shopkeeper -> what the database takes. Returns { error } or { tiers }. */
export function tiersFromRows(rows, retailPrice) {
  const tiers = [];
  const seen = new Set();
  for (const r of rows || []) {
    if (r.minQty === '' && r.price === '') continue;
    const min = Number(r.minQty), price = Number(r.price);
    if (!(min > 1)) return { error: 'A bulk price starts from more than 1.' };
    if (!(price > 0)) return { error: 'Enter a price for every bulk row.' };
    if (retailPrice != null && price >= Number(retailPrice)) return { error: 'A bulk price must be lower than the normal price.' };
    if (seen.has(min)) return { error: 'Two bulk prices start from the same quantity.' };
    seen.add(min);
    tiers.push({ min_qty: min, unit_price: price, kind: r.kind === 'WHOLESALE' ? 'WHOLESALE' : 'BULK' });
  }
  tiers.sort((a, b) => a.min_qty - b.min_qty);
  for (let i = 1; i < tiers.length; i++) if (tiers[i].unit_price >= tiers[i - 1].unit_price) return { error: 'Bigger quantities must have a lower price.' };
  return { tiers };
}
export const rowsFromTiers = (tiers) => (tiers || []).map((t) => ({ minQty: String(t.min_qty), price: String(t.unit_price), kind: t.kind }));

/** Shop form checks before we call the database (the database checks again). Returns an error sentence or null.
 *  `biz` is what My Business Profile already holds (name, town, pin, phone, collection): those are never typed again here. */
export function profileError(f, biz = {}) {
  if (!biz.display_name || biz.display_name.trim().length < 2) return 'Set your business name in My Business Profile first.';
  if (f.isPublic && !biz.town) return 'Add your shop place, with the town, in My Business Profile before showing the shop to shoppers.';
  if (f.isPublic && !biz.collection_enabled && !f.deliveryEnabled) return 'Allow collection (in My Business Profile) or delivery before showing the shop to shoppers.';
  if (f.deliveryEnabled && f.deliveryFee !== '' && f.deliveryFee != null && !(Number(f.deliveryFee) >= 0)) return 'The delivery fee must be zero or more, or leave it empty to agree it with each shopper.';
  if (f.sharePin && (biz.latitude == null || biz.longitude == null)) return 'Add a map pin to your shop place in My Business Profile before sharing it.';
  if (f.showPhone && !biz.phone) return 'Add the business phone number before showing it to shoppers.';
  return null;
}

// Errors: one sentence a shopkeeper understands, never raw database text.
const SAFE_CODES = new Set(['22023', 'P0404', 'P0409', 'P0412', 'P0413', 'P0414']);   // the database writes these messages for people
export function mapMarketError(err) {
  const code = String(err?.code || '');
  const msg = String(err?.message || '');
  if (/failed to fetch|network|offline/i.test(msg) && !code) return { kind: 'offline', message: 'No internet. Nothing was changed.' };
  if (code === '42501') return { kind: 'denied', message: 'You do not have permission for this, or it is no longer available to you.' };
  if (SAFE_CODES.has(code) && msg) return { kind: code === 'P0413' ? 'state' : 'rule', message: msg };
  return { kind: 'unknown', message: 'Something went wrong. Please try again.' };
}
