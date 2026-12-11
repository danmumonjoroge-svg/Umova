// node --test tests/market_helpers.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { sellerActions, needsReason, tiersFromRows, profileError, mapMarketError, suggestKey, whyHidden, FILTERS, orderLabel, handoverHint } from '../utils/marketHelpers.js';

const names = (o) => sellerActions(o).map((a) => a[0]);
test('a new order can be accepted or declined; declining needs a reason', () => {
  assert.deepEqual(names({ status: 'PLACED', fulfilment: 'COLLECTION' }), ['ACCEPT', 'REJECT']);
  assert.equal(needsReason('REJECT'), true); assert.equal(needsReason('ACCEPT'), false);
});
test('the last step depends on how the shopper receives the goods', () => {
  assert.deepEqual(names({ status: 'READY', fulfilment: 'COLLECTION' }), ['COLLECTED']);
  assert.deepEqual(names({ status: 'READY', fulfilment: 'SELLER_DELIVERY' }), ['DISPATCH']);
  assert.deepEqual(names({ status: 'READY', fulfilment: 'TRANSPORTER' }), ['COLLECTED']);
  assert.equal(sellerActions({ status: 'READY', fulfilment: 'TRANSPORTER' })[0][1], 'Handed to transporter');
});
test('finished orders get no buttons', () => { for (const s of ['COMPLETED', 'REJECTED', 'CANCELLED', 'DISPATCHED', 'COLLECTED']) assert.deepEqual(names({ status: s, fulfilment: 'COLLECTION' }), []); });
test('only transporter orders carry the hand-over warning', () => {
  assert.match(handoverHint({ fulfilment: 'TRANSPORTER' }), /responsible/); assert.equal(handoverHint({ fulfilment: 'COLLECTION' }), null);
});
test('filters sort orders into the three tabs', () => {
  const tab = (s) => FILTERS.find((f) => f.test({ status: s })).key;
  assert.equal(tab('PLACED'), 'NEW'); assert.equal(tab('READY'), 'OPEN'); assert.equal(tab('COMPLETED'), 'DONE'); assert.equal(tab('CANCELLED'), 'DONE');
});
test('bulk prices: valid rows pass, bad rows say why', () => {
  assert.deepEqual(tiersFromRows([{ minQty: '10', price: '270' }, { minQty: '50', price: '260', kind: 'WHOLESALE' }], 290).tiers.map((t) => [t.min_qty, t.unit_price, t.kind]), [[10, 270, 'BULK'], [50, 260, 'WHOLESALE']]);
  assert.match(tiersFromRows([{ minQty: '10', price: '300' }], 290).error, /lower than the normal price/);
  assert.match(tiersFromRows([{ minQty: '1', price: '200' }], 290).error, /more than 1/);
  assert.match(tiersFromRows([{ minQty: '10', price: '270' }, { minQty: '10', price: '260' }], 290).error, /same quantity/);
  assert.match(tiersFromRows([{ minQty: '10', price: '260' }, { minQty: '50', price: '270' }], 290).error, /lower price/);
  assert.deepEqual(tiersFromRows([{ minQty: '', price: '' }], 290).tiers, []);
});
test('shop form: needs a name, a town and at least one way to receive goods', () => {
  const ok = { displayName: 'Juma', town: 'CBD', collectionEnabled: true };
  assert.equal(profileError(ok), null);
  assert.match(profileError({ ...ok, displayName: 'J' }), /shop name/);
  assert.match(profileError({ ...ok, town: '' }), /town/);
  assert.match(profileError({ ...ok, collectionEnabled: false }), /at least one way/);
  assert.match(profileError({ ...ok, deliveryEnabled: true, deliveryFee: '-5' }), /zero or more/);
  assert.equal(profileError({ ...ok, deliveryEnabled: true, deliveryFee: '' }), null);   // empty = agreed with the shopper
  assert.match(profileError({ ...ok, sharePin: true, latitude: '', longitude: '' }), /coordinates/);
});
test('errors become sentences; raw database text never reaches the screen', () => {
  assert.match(mapMarketError({ code: '42501', message: 'permission denied for table x' }).message, /permission/);
  assert.equal(mapMarketError({ code: 'P0413', message: 'This order is placed and cannot do "dispatch".' }).message, 'This order is placed and cannot do "dispatch".');
  assert.equal(mapMarketError({ code: 'XX000', message: 'relation market_orders does not exist' }).message, 'Something went wrong. Please try again.');
  assert.equal(mapMarketError({ message: 'TypeError: Failed to fetch' }).kind, 'offline');
});
test('small helpers', () => {
  assert.equal(suggestKey('Safi Cooking Oil', '5L'), 'safi-cooking-oil-5l');
  assert.equal(suggestKey('', ''), null);
  assert.equal(whyHidden('OUT_OF_STOCK'), 'Out of stock'); assert.equal(whyHidden(null), null);
  assert.equal(orderLabel('PLACED'), 'New: needs your answer');
});
