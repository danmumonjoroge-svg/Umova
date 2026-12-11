// src/pos-erp/utils/networkHelpers.js
//
// Pure helpers for My Business Network (no React, no Supabase) so they can be unit-tested with `node --test`.
// Everything a shopkeeper reads on screen (status words, "KES 1,200", "2h ago", error sentences) is decided here.

import { isNetworkFailure } from '../offline/netErrors.js';

// ── status words (simple language, one list for both sides) ──────────────────────────────────────────────────────
export const STATUS = {
  AWAITING_CONFIRMATION: { tone: 'warn', buyer: 'Waiting for supplier', seller: 'Needs your answer', short: 'Awaiting confirmation' },
  CONFIRMED:             { tone: 'info', buyer: 'Confirmed', seller: 'Confirmed', short: 'Confirmed' },
  PREPARING:             { tone: 'info', buyer: 'Being prepared', seller: 'Preparing', short: 'Preparing' },
  DISPATCHED:            { tone: 'info', buyer: 'On the way', seller: 'Sent', short: 'Dispatched' },
  PARTIALLY_RECEIVED:    { tone: 'info', buyer: 'Partly received', seller: 'Partly received', short: 'Partly received' },
  RECEIVED:              { tone: 'good', buyer: 'Received', seller: 'Received', short: 'Received' },
  CANCELLED:             { tone: 'neutral', buyer: 'Cancelled', seller: 'Cancelled', short: 'Cancelled' },
  DISPUTED:              { tone: 'bad', buyer: 'Problem reported', seller: 'Problem reported', short: 'Disputed' },
};
export const statusLabel = (status, side) => (STATUS[status] ? STATUS[status][side === 'SALES' || side === 'SUPPLIER' ? 'seller' : 'buyer'] : String(status || ''));
export const statusTone = (status) => STATUS[status]?.tone || 'neutral';

/** The 5-stage progress bar. Returns { steps:[{label,state:'done'|'now'|'todo'}], note } ; cancelled/disputed get a note instead of a false "done". */
export const PROGRESS_STEPS = ['Sent', 'Confirmed', 'Preparing', 'On the way', 'Received'];
const STEP_AT = { AWAITING_CONFIRMATION: 0, CONFIRMED: 1, PREPARING: 2, DISPATCHED: 3, PARTIALLY_RECEIVED: 3, RECEIVED: 4 };
export function progressFor(status) {
  if (status === 'CANCELLED') return { steps: PROGRESS_STEPS.map((label) => ({ label, state: 'todo' })), note: 'This order was cancelled.' };
  const at = status === 'DISPUTED' ? 3 : STEP_AT[status] ?? 0;
  return {
    steps: PROGRESS_STEPS.map((label, i) => ({ label, state: status === 'RECEIVED' ? 'done' : i < at ? 'done' : i === at ? 'now' : 'todo' })),
    note: status === 'DISPUTED' ? 'A problem was reported with this delivery.' : null,
  };
}

// ── numbers and dates ────────────────────────────────────────────────────────────────────────────────────────────
export const money = (n) => (n == null || n === '' || Number.isNaN(Number(n)) ? '—' : `KES ${Number(n).toLocaleString('en-KE', { maximumFractionDigits: 2 })}`);
export const qtyText = (n) => (n == null ? '—' : Number(n).toLocaleString('en-KE', { maximumFractionDigits: 3 }));

/** "just now", "5 min ago", "2h ago", "3 days ago". Empty string when unknown. */
export function timeAgo(iso, now = Date.now()) {
  if (!iso) return '';
  const t = new Date(iso).getTime();
  if (Number.isNaN(t)) return '';
  const s = Math.max(0, Math.round((now - t) / 1000));
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)}h ago`;
  const d = Math.floor(s / 86400);
  return d === 1 ? 'yesterday' : `${d} days ago`;
}

export const STOCK_BAND = {
  IN_STOCK:  { label: 'In stock', tone: 'good' },
  AVAILABLE: { label: 'Available', tone: 'good' },
  LOW:       { label: 'Low stock', tone: 'warn' },
  OUT:       { label: 'Out of stock', tone: 'bad' },
};
export const stockBand = (code) => STOCK_BAND[code] || null;   // null = supplier chose not to show stock

export const deliveryText = (days) => (days == null ? 'Ask supplier' : days === 0 ? 'Same day' : days === 1 ? '1 day' : `${days} days`);

/** What the buyer is expected to pay for this much of one offer. null when the supplier will quote the price. */
export function estTotal(price, qty, fee = 0, method = 'DELIVERY') {
  if (price == null || !(qty > 0)) return null;
  return Math.round((Number(price) * Number(qty) + (method === 'COLLECTION' ? 0 : Number(fee || 0))) * 100) / 100;
}

// ── comparing offers: the SERVER decides every number and every "best" mark (network_compare_offers); nothing is worked out here ─────────────
/** Why an offer cannot be bought at the quantity asked, as one sentence. null when it can. */
export function problemText(problem, needed) {
  if (problem === 'BELOW_MIN') return `Below the smallest order (needs ${qtyText(needed)})`;
  if (problem === 'NOT_MULTIPLE') return `Sold in multiples (next: ${qtyText(needed)})`;
  if (problem === 'EXPIRED') return 'This offer has ended';
  if (problem === 'NOT_STARTED') return 'This offer has not started yet';
  return null;
}
/** "50 or more: KES 90 each" */
export const tierText = (t) => `${qtyText(t.min_qty)} or more: ${money(t.unit_price)} each`;
/** Turns the supplier's form rows [{minQty, price}] into the list the server wants. Blank rows are skipped; the server checks every rule. */
export function tiersFromRows(rows) {
  return (rows || []).filter((r) => String(r.minQty ?? '').trim() !== '' || String(r.price ?? '').trim() !== '')
    .map((r) => ({ min_qty: Number(r.minQty), unit_price: Number(r.price), valid_from: r.validFrom || null, valid_until: r.validUntil || null }));
}
export const rowsFromTiers = (tiers) => (tiers || []).map((t) => ({ minQty: String(t.min_qty), price: String(t.unit_price), validFrom: t.valid_from || '', validUntil: t.valid_until || '' }));

// ── shared catalogue: how a product is described and compared across sellers ────────────────────────────────────
const PACK_WORD = { UNIT: '', CARTON: 'carton', BALE: 'bale', CRATE: 'crate', SACK: 'sack', OTHER: '' };
const qtyPlain = (n) => Number(n).toLocaleString('en-KE', { maximumFractionDigits: 3 });

/** "2 L", "12 x 500 ml carton", "50 kg sack". Empty when the shared product has no size yet. */
export function packLabel(p) {
  if (!p) return '';
  const size = p.net_content_qty != null && p.net_content_unit ? `${qtyPlain(p.net_content_qty)} ${p.net_content_unit}` : '';
  const n = Number(p.units_per_pack) > 1 ? `${qtyPlain(p.units_per_pack)} x ` : '';
  const word = PACK_WORD[p.pack_type] || '';
  return [`${n}${size}`.trim(), word].filter(Boolean).join(' ');
}

/** The line a buyer reads: "Fresh Fri Cooking Oil Vegetable, 2 L". Falls back to the seller's own item name when not linked. */
export function productTitle(o) {
  const name = o?.catalogue_name || o?.name;
  if (!name) return o?.product_name || '';
  const generic = !o.brand || /^generic/i.test(o.brand);
  const head = [generic ? null : o.brand, name, o.variant].filter(Boolean).join(' ');
  const pack = packLabel(o);
  return pack ? `${head}, ${pack}` : head;
}

const BASE_VIEW = { MASS: { factor: 1000, per: 'kg' }, VOLUME: { factor: 1000, per: 'L' }, COUNT: { factor: 1, per: 'piece' }, LENGTH: { factor: 1000, per: 'm' } };
/** Cost per kg / L / piece / m so different pack sizes can be compared fairly. null when the offer has no price or the product has no size. */
export function perUnitText(pricePerBase, dimension) {
  const v = BASE_VIEW[dimension];
  if (pricePerBase == null || !v) return null;
  return `${money(Math.round(Number(pricePerBase) * v.factor * 100) / 100)} / ${v.per}`;
}

// ── references and retries ───────────────────────────────────────────────────────────────────────────────────────
export function newClientRef(prefix = 'NETORD') {
  const webCrypto = typeof crypto !== 'undefined' ? crypto : undefined;   // `globalThis` is not known to the app's lint rules
  const u = (webCrypto?.randomUUID?.() || `${Date.now().toString(16)}${Math.random().toString(16).slice(2)}${Math.random().toString(16).slice(2)}`).replace(/-/g, '');
  return `${prefix}-${u.slice(0, 20).toUpperCase()}`;   // the server requires at least 8 characters
}
/** The same request must reuse its reference (safe retry); a changed request must get a new one. */
export const orderSignature = (o) => JSON.stringify([o.offerId, Number(o.qty), o.method, (o.address || '').trim(), (o.note || '').trim(), ...(o.quoteId ? [o.quoteId] : [])]);   // the quote joins the signature only when there is one, so an order without it is signed as before

// ── errors: one sentence a shopkeeper understands, never raw database text ──────────────────────────────────────
const SAFE_CODES = new Set(['22023', 'P0411', 'P0412', 'P0413', 'P0414', 'P0418']);   // the database writes these messages for people
export function mapNetworkError(err) {
  if (isNetworkFailure(err)) return { kind: 'offline', message: 'No internet. Nothing was changed.', unsure: true };
  const code = String(err?.code || '');
  const msg = String(err?.message || '');
  if (code === 'P0410') return { kind: 'price_changed', message: 'The price has changed. Please check the new total.', newTotal: Number(err?.details) || null };
  if (code === 'P0409') return { kind: 'conflict', message: 'This request was already used for a different order. Start again.' };
  if (code === '42501') return { kind: 'denied', message: 'You do not have permission for this, or it is no longer available to you.' };
  if (SAFE_CODES.has(code) && msg) return { kind: code === 'P0412' ? 'stock' : 'rule', message: msg };
  return { kind: 'unknown', message: 'Something went wrong. Please try again.' };
}

// ── business profile, places and verification (phase57) ──────────────────────────────────────────────────────────
export const TRADE_ROLES = [
  { value: 'BUYER', label: 'I buy stock' },
  { value: 'SUPPLIER', label: 'I supply stock' },
  { value: 'CARRIER', label: 'I deliver goods' },
];
export const DOC_KINDS = [
  { value: 'BUSINESS_REGISTRATION', label: 'Business registration' },
  { value: 'KRA_PIN', label: 'KRA PIN certificate' },
  { value: 'ID', label: 'Owner ID' },
  { value: 'PREMISES', label: 'Shop or premises' },
  { value: 'OTHER', label: 'Other' },
];

/** A pin coordinate typed by a person. Returns { value } (rounded to 6 places) or { error } in plain words. The database checks again. */
export function parseCoordinate(text, kind) {
  const limit = kind === 'lat' ? 90 : 180;
  const name = kind === 'lat' ? 'Latitude' : 'Longitude';
  const t = String(text ?? '').trim().replace(',', '.');
  if (t === '') return { error: `${name} is needed. Use “Use my location” or type it.` };
  if (!/^-?\d{1,3}(\.\d+)?$/.test(t)) return { error: `${name} must be a number such as ${kind === 'lat' ? '-1.2921' : '36.8219'}.` };
  const n = Number(t);
  if (Math.abs(n) > limit) return { error: `${name} must be between -${limit} and ${limit}.` };
  return { value: Math.round(n * 1e6) / 1e6 };
}

const dateText = (iso) => {
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? null : d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Africa/Nairobi' });
};
/** One line a shopkeeper understands for the verification state the server reports (it already turns an old approval into EXPIRED). */
export function verificationText(v) {
  const status = v?.status || 'NOT_VERIFIED';
  const reason = v?.latest?.status === 'REJECTED' ? v.latest.decision_reason : null;
  if (status === 'VERIFIED') return { tone: 'good', text: 'Verified', detail: v.expires_at && dateText(v.expires_at) ? `Until ${dateText(v.expires_at)}` : null, canApply: false };
  if (status === 'PENDING') return { tone: 'warn', text: 'Waiting for review', detail: 'We will tell you when it is checked.', canApply: false, canWithdraw: true };
  if (status === 'REJECTED') return { tone: 'bad', text: 'Not approved', detail: reason || null, canApply: true };
  if (status === 'EXPIRED') return { tone: 'warn', text: 'Verification ended', detail: 'Apply again to get the badge back.', canApply: true };
  return { tone: 'neutral', text: 'Not verified', detail: null, canApply: true };
}

/** The document rows on the form -> what the server expects. Blank rows are ignored. */
export function docsFromRows(rows) {
  return (rows || []).filter((r) => String(r?.ref || '').trim() !== '').map((r) => {
    const d = { kind: r.kind || 'OTHER', ref: String(r.ref).trim() };
    if (String(r.note || '').trim() !== '') d.note = String(r.note).trim();
    return d;
  });
}

/** "Wholesaler, Distributor" typed by a person -> a clean list (the server allows 8 of up to 40 characters). */
export const typesFromText = (text) => [...new Set(String(text || '').split(',').map((s) => s.trim()).filter(Boolean))];

// ── delivery (phase59) ────────────────────────────────────────────────────────────────────────────────────────────
/** Weight or size typed by a person. Empty means "not given" (null). Returns { value } (a number or null) or { error } in plain words. The database checks again. */
export function parseLoadInput(text, label, max) {
  const t = String(text ?? '').trim().replace(',', '.');
  if (t === '') return { value: null };
  const n = Number(t);
  if (!Number.isFinite(n) || n <= 0) return { error: `${label} must be more than zero, or left empty.` };
  if (n > max) return { error: `${label} cannot be more than ${max}.` };
  return { value: n };
}
/** The free-delivery amount typed by a seller. Empty means no free delivery. */
export function parseFreeDelivery(text) {
  const t = String(text ?? '').trim().replace(/,/g, '');
  if (t === '') return { value: null };
  const n = Number(t);
  if (!Number.isFinite(n) || n <= 0) return { error: 'The free-delivery amount must be more than zero, or left empty.' };
  if (n > 100000000) return { error: 'That amount is too large.' };
  return { value: Math.round(n * 100) / 100 };
}

// ── trips (phase61) ───────────────────────────────────────────────────────────────────────────────────────────────
const SHIPMENT_LABEL = { DISPATCHED: 'Left the supplier', IN_TRANSIT: 'On the way', ARRIVED: 'Arrived in your area', OUT_FOR_DELIVERY: 'Out for delivery', DELIVERED: 'Delivered' };
export const shipmentLabel = (status, side) => (status === 'ARRIVED' && side === 'SUPPLIER' ? 'Arrived in the buyer\'s area' : status === 'DISPATCHED' && side === 'SUPPLIER' ? 'Left you' : SHIPMENT_LABEL[status] || status);
/** The steps a supplier may take next (the database enforces the same rules). */
export const nextShipmentSteps = (status) => ({ DISPATCHED: [['IN_TRANSIT', 'Mark on the way']], IN_TRANSIT: [['ARRIVED', 'Mark arrived'], ['OUT_FOR_DELIVERY', 'Mark out for delivery']], ARRIVED: [['OUT_FOR_DELIVERY', 'Mark out for delivery']] }[status] || []);
/** Driver phone typed by a person: digits, spaces and a leading +, 7 to 16 characters. Empty is fine. */
export function parseDriverPhone(text) {
  const t = String(text ?? '').trim();
  if (t === '') return { value: null };
  if (!/^\+?[0-9 ]{7,16}$/.test(t)) return { error: 'Enter the driver phone with digits only, for example 0712 345 678.' };
  return { value: t };
}

// ── receipt (phase62) ─────────────────────────────────────────────────────────────────────────────────────────────
/** How much of a line was sent and is still to be received. */
export const outstandingQty = (l) => Math.max(Number(l.qty_dispatched || 0) - Number(l.qty_received || 0), 0);
/** The lines of a receipt from what a person typed ('' or missing means everything outstanding). Returns { lines } or { error }. */
export function receiptLines(lines, typed = {}) {
  const out = [];
  for (const l of lines) {
    const left = outstandingQty(l);
    if (left <= 0) continue;
    const raw = typed[l.line_id];
    const q = raw === undefined || raw === '' ? left : Number(raw);
    if (!Number.isFinite(q) || q < 0) return { error: `Enter how many "${l.product_name}" arrived.` };
    if (q > left) return { error: `Only ${left} of "${l.product_name}" is still to be received.` };
    out.push({ line_id: l.line_id, quantity: q });
  }
  if (!out.some((x) => x.quantity > 0)) return { error: 'Enter at least one quantity that arrived.' };
  return { lines: out };
}
