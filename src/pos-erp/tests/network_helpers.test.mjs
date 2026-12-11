// Run: node --test tests/network_helpers.test.mjs   (from src/pos-erp)
import test from 'node:test';
import assert from 'node:assert/strict';
import { packLabel, productTitle, perUnitText, statusLabel, statusTone, progressFor, money, timeAgo, estTotal, problemText, tierText, tiersFromRows, rowsFromTiers, newClientRef, orderSignature, mapNetworkError, deliveryText, stockBand, parseCoordinate, verificationText, docsFromRows, typesFromText } from '../utils/networkHelpers.js';

test('status words differ by side and never call an unanswered order "confirmed"', () => {
  assert.equal(statusLabel('AWAITING_CONFIRMATION', 'PURCHASES'), 'Waiting for supplier');
  assert.equal(statusLabel('AWAITING_CONFIRMATION', 'SALES'), 'Needs your answer');
  assert.equal(statusLabel('DISPATCHED', 'BUYER'), 'On the way');
  assert.equal(statusTone('DISPUTED'), 'bad');
});

test('progress: dispatched is not received; cancelled shows no false progress', () => {
  const p = progressFor('DISPATCHED').steps.map((s) => s.state);
  assert.deepEqual(p, ['done', 'done', 'done', 'now', 'todo']);
  assert.ok(progressFor('CANCELLED').steps.every((s) => s.state === 'todo'));
  assert.ok(progressFor('RECEIVED').steps.every((s) => s.state === 'done'));
  assert.ok(progressFor('DISPUTED').note);
});

test('money and dates are safe on missing values', () => {
  assert.equal(money(1234.5), 'KES 1,234.5');
  assert.equal(money(null), '—'); assert.equal(money('x'), '—');
  const now = Date.parse('2026-10-27T12:00:00Z');
  assert.equal(timeAgo('2026-10-27T11:59:30Z', now), 'just now');
  assert.equal(timeAgo('2026-10-27T10:00:00Z', now), '2h ago');
  assert.equal(timeAgo('2026-10-26T10:00:00Z', now), 'yesterday');
  assert.equal(timeAgo(null, now), ''); assert.equal(timeAgo('garbage', now), '');
  assert.equal(deliveryText(null), 'Ask supplier'); assert.equal(deliveryText(0), 'Same day');
});

test('estimated total: collection has no delivery fee; unknown price gives null (never a fake number)', () => {
  assert.equal(estTotal(100, 5, 50, 'DELIVERY'), 550);
  assert.equal(estTotal(100, 5, 50, 'COLLECTION'), 500);
  assert.equal(estTotal(null, 5, 50), null);
  assert.equal(estTotal(100, 0, 50), null);
  assert.equal(estTotal(0.1, 3, 0), 0.3);
});

test('stock band: unknown (supplier hides stock) is null, not "in stock"', () => {
  assert.equal(stockBand(null), null); assert.equal(stockBand('LOW').tone, 'warn');
});

test('price breaks: form rows become the list the server wants; blanks are skipped; words for problems', () => {
  const tiers = tiersFromRows([{ minQty: '50', price: '90' }, { minQty: '', price: '' }, { minQty: '100', price: '80', validUntil: '2030-12-31' }]);
  assert.deepEqual(tiers.map((t) => [t.min_qty, t.unit_price, t.valid_until]), [[50, 90, null], [100, 80, '2030-12-31']]);
  assert.deepEqual(tiersFromRows(null), []);
  assert.equal(rowsFromTiers([{ min_qty: 50, unit_price: 90, valid_from: null, valid_until: null }])[0].minQty, '50');
  assert.equal(tierText({ min_qty: 50, unit_price: 90 }), '50 or more: KES 90 each');
  assert.match(problemText('BELOW_MIN', 10), /needs 10/);
  assert.match(problemText('NOT_MULTIPLE', 8), /next: 8/);
  assert.equal(problemText(null), null);
  assert.equal(problemText('EXPIRED'), 'This offer has ended');
});

test('references: unique, long enough for the server (8+), and a changed request gets a new signature', () => {
  const a = newClientRef(), b = newClientRef();
  assert.notEqual(a, b); assert.ok(a.length >= 8 && /^NETORD-[0-9A-Z]{20}$/.test(a));
  const base = { offerId: 'o1', qty: 5, method: 'COLLECTION', address: ' ', note: '' };
  assert.equal(orderSignature(base), orderSignature({ ...base, qty: '5', address: '' }), 'whitespace and number-vs-string do not change the request');
  assert.notEqual(orderSignature(base), orderSignature({ ...base, qty: 6 }));
});

test('errors become one plain sentence; raw database text is never shown', () => {
  assert.equal(mapNetworkError({ message: 'TypeError: Failed to fetch' }).kind, 'offline');
  assert.equal(mapNetworkError({ message: 'TypeError: Failed to fetch' }).unsure, true);
  const pc = mapNetworkError({ code: 'P0410', message: 'x', details: '240' }); assert.equal(pc.kind, 'price_changed'); assert.equal(pc.newTotal, 240);
  assert.equal(mapNetworkError({ code: 'P0412', message: 'Only 3 of "Sugar" available right now.' }).message, 'Only 3 of "Sugar" available right now.');
  assert.equal(mapNetworkError({ code: '42501', message: 'row-level security policy for table "network_orders"' }).message.includes('network_orders'), false);
  assert.equal(mapNetworkError({ code: 'XX000', message: 'relation "network_orders" does not exist' }).message, 'Something went wrong. Please try again.');
  assert.equal(mapNetworkError({ code: 'P0409', message: 'x' }).kind, 'conflict');
});

test('pack label reads like a shelf label', () => {
  assert.equal(packLabel({ net_content_qty: 2, net_content_unit: 'L', units_per_pack: 1, pack_type: 'UNIT' }), '2 L');
  assert.equal(packLabel({ net_content_qty: 500, net_content_unit: 'ml', units_per_pack: 12, pack_type: 'CARTON' }), '12 x 500 ml carton');
  assert.equal(packLabel({ net_content_qty: 50, net_content_unit: 'kg', units_per_pack: 1, pack_type: 'SACK' }), '50 kg sack');
  assert.equal(packLabel({ net_content_qty: null, net_content_unit: null, units_per_pack: 1, pack_type: 'UNIT' }), '');
  assert.equal(packLabel(null), '');
});

test('product title: brand, name, variant, pack; generic brand is not shown; unlinked offers keep the seller name', () => {
  const oil = { brand: 'Fresh Fri', catalogue_name: 'Cooking Oil', variant: 'Vegetable', net_content_qty: 2, net_content_unit: 'L', units_per_pack: 1, pack_type: 'UNIT', product_name: 'oil (shop)' };
  assert.equal(productTitle(oil), 'Fresh Fri Cooking Oil Vegetable, 2 L');
  assert.equal(productTitle({ ...oil, brand: 'Generic / Unbranded', variant: null }), 'Cooking Oil, 2 L');
  assert.equal(productTitle({ product_name: 'Flour 2kg', catalogue_name: null, brand: null }), 'Flour 2kg');
  assert.equal(productTitle({ name: 'Sugar', brand: 'Generic / Unbranded' }), 'Sugar');
  assert.equal(productTitle(null), '');
});

test('price per unit lets different pack sizes be compared; unknown stays unknown', () => {
  assert.equal(perUnitText(0.325, 'VOLUME'), 'KES 325 / L');
  assert.equal(perUnitText(0.14, 'MASS'), 'KES 140 / kg');
  assert.equal(perUnitText(12.5, 'COUNT'), 'KES 12.5 / piece');
  assert.equal(perUnitText(null, 'MASS'), null);
  assert.equal(perUnitText(1, null), null);
});

test('a catalogue conflict (P0418) shows the database sentence, not a generic error', () => {
  const e = mapNetworkError({ code: 'P0418', message: 'You already sell this product from another item. Pause or remove that offer first.' });
  assert.equal(e.kind, 'rule');
  assert.match(e.message, /already sell this product/);
});

test('pin coordinates: plain words for a bad entry, a clean rounded number for a good one', () => {
  assert.deepEqual(parseCoordinate('-1.2921', 'lat'), { value: -1.2921 });
  assert.deepEqual(parseCoordinate(' 36,8219 ', 'lng'), { value: 36.8219 });   // a comma decimal is accepted
  assert.equal(parseCoordinate('-1.12345678', 'lat').value, -1.123457);
  assert.match(parseCoordinate('', 'lat').error, /needed/);
  assert.match(parseCoordinate('abc', 'lng').error, /number/);
  assert.match(parseCoordinate('91', 'lat').error, /between -90 and 90/);
  assert.match(parseCoordinate('181', 'lng').error, /between -180 and 180/);
  assert.equal(parseCoordinate('90', 'lat').value, 90);
  assert.equal(parseCoordinate('1e3', 'lat').error !== undefined, true, 'exponent notation is not accepted');
});

test('verification wording follows the server state and only offers "apply" when applying is allowed', () => {
  assert.deepEqual([verificationText(null).text, verificationText(null).canApply], ['Not verified', true]);
  const v = verificationText({ status: 'VERIFIED', expires_at: '2027-03-05T12:00:00Z' });
  assert.deepEqual([v.tone, v.text, v.canApply], ['good', 'Verified', false]);
  assert.match(v.detail, /^Until 5 Mar 2027$/);
  assert.equal(verificationText({ status: 'PENDING' }).canWithdraw, true);
  const r = verificationText({ status: 'REJECTED', latest: { status: 'REJECTED', decision_reason: 'Certificate unreadable' } });
  assert.deepEqual([r.tone, r.detail, r.canApply], ['bad', 'Certificate unreadable', true]);
  assert.equal(verificationText({ status: 'EXPIRED' }).canApply, true);
  assert.equal(verificationText({ status: 'EXPIRED' }).text, 'Verification ended');
});

test('document rows and business types are cleaned before sending', () => {
  assert.deepEqual(docsFromRows([{ kind: 'KRA_PIN', ref: ' docs/pin.pdf ' }, { kind: 'ID', ref: '  ' }, { kind: '', ref: 'x', note: ' hi ' }]),
    [{ kind: 'KRA_PIN', ref: 'docs/pin.pdf' }, { kind: 'OTHER', ref: 'x', note: 'hi' }]);
  assert.deepEqual(docsFromRows(null), []);
  assert.deepEqual(typesFromText(' Wholesaler, ,Distributor, Wholesaler '), ['Wholesaler', 'Distributor']);
  assert.deepEqual(typesFromText(''), []);
});

import { parseLoadInput, parseFreeDelivery } from '../utils/networkHelpers.js';
test('parseLoadInput: empty means not given; zero, negative, text and huge values are refused in words', () => {
  assert.deepEqual(parseLoadInput('', 'Weight', 100), { value: null });
  assert.deepEqual(parseLoadInput(' 2,5 ', 'Weight', 100), { value: 2.5 });
  for (const bad of ['0', '-1', 'abc']) assert.match(parseLoadInput(bad, 'Weight', 100).error, /Weight must be more than zero/);
  assert.match(parseLoadInput('101', 'Weight', 100).error, /cannot be more than 100/);
});
test('parseFreeDelivery: commas are fine, empty means none, zero and too large are refused', () => {
  assert.deepEqual(parseFreeDelivery('15,000'), { value: 15000 });
  assert.deepEqual(parseFreeDelivery(''), { value: null });
  assert.ok(parseFreeDelivery('0').error && parseFreeDelivery('1e12').error);
});

test('orderSignature: a delivery quote changes the request; no quote leaves the signature as it was; P0414 is shown in plain words', () => {
  const base = { offerId: 'o1', qty: 5, method: 'DELIVERY', address: 'a', note: '' };
  assert.equal(orderSignature(base), JSON.stringify(['o1', 5, 'DELIVERY', 'a', '']), 'unchanged without a quote');
  assert.notEqual(orderSignature(base), orderSignature({ ...base, quoteId: 'q1' }));
  const m = mapNetworkError({ code: 'P0414', message: 'The delivery quote has expired. Ask for a new one.' });
  assert.equal(m.kind, 'rule'); assert.match(m.message, /expired/);
});

import { shipmentLabel, nextShipmentSteps, parseDriverPhone } from '../utils/networkHelpers.js';
test('trips: labels differ by side, next steps follow the database rules, phone check', () => {
  assert.equal(shipmentLabel('DISPATCHED', 'BUYER'), 'Left the supplier');
  assert.equal(shipmentLabel('DISPATCHED', 'SUPPLIER'), 'Left you');
  assert.deepEqual(nextShipmentSteps('DISPATCHED').map((x) => x[0]), ['IN_TRANSIT']);
  assert.deepEqual(nextShipmentSteps('IN_TRANSIT').map((x) => x[0]), ['ARRIVED', 'OUT_FOR_DELIVERY']);
  assert.deepEqual(nextShipmentSteps('ARRIVED').map((x) => x[0]), ['OUT_FOR_DELIVERY']);
  assert.deepEqual(nextShipmentSteps('OUT_FOR_DELIVERY'), []);
  assert.deepEqual(parseDriverPhone(''), { value: null });
  assert.deepEqual(parseDriverPhone('0712 345 678'), { value: '0712 345 678' });
  assert.ok(parseDriverPhone('abc').error && parseDriverPhone('123').error);
});

import { outstandingQty, receiptLines } from '../utils/networkHelpers.js';
test('receipt: what is still to receive, default quantities, and plain refusals', () => {
  const lines = [{ line_id: 'a', product_name: 'Sugar', qty_dispatched: 10, qty_received: 4 }, { line_id: 'b', product_name: 'Rice', qty_dispatched: 5, qty_received: 5 }, { line_id: 'c', product_name: 'Oil', qty_dispatched: 3, qty_received: 0 }];
  assert.equal(outstandingQty(lines[0]), 6); assert.equal(outstandingQty(lines[1]), 0);
  assert.deepEqual(receiptLines(lines), { lines: [{ line_id: 'a', quantity: 6 }, { line_id: 'c', quantity: 3 }] }, 'empty means everything still to come; fully received lines are left out');
  assert.deepEqual(receiptLines(lines, { a: '2', c: '0' }), { lines: [{ line_id: 'a', quantity: 2 }, { line_id: 'c', quantity: 0 }] });
  assert.match(receiptLines(lines, { a: '7' }).error, /Only 6 of "Sugar"/);
  assert.match(receiptLines(lines, { a: 'x' }).error, /Enter how many/);
  assert.match(receiptLines(lines, { a: '0', c: '0' }).error, /at least one/);
  assert.match(receiptLines([lines[1]]).error, /at least one/);
  assert.equal(shipmentLabel('DELIVERED', 'BUYER'), 'Delivered');
});
