import test from 'node:test';
import assert from 'node:assert/strict';
import { singleShop, multiShop, convenience, compareBasket, estimatedSaving } from '../src/market/lib/compare.js';

const o = (seller_id, name, price, qty, extra = {}) => ({ listing_id: seller_id + price, seller_id, seller_name: name, town: name === 'A' ? 'CBD' : 'Westlands', unit_price: price, line_total: price * qty, collection: true, delivery: false, delivery_fee: null, ...extra });
const items = [{ key: 'oil', qty: 1 }, { key: 'sugar', qty: 2 }];
const offers = {
  oil: [o('A', 'A', 1350, 1), o('B', 'B', 1390, 1, { delivery: true, delivery_fee: 0 })],
  sugar: [o('B', 'B', 290, 2, { delivery: true, delivery_fee: 0 }), o('A', 'A', 295, 2)],
};

test('single shop picks the cheapest shop that has everything', () => {
  const s = singleShop(items, offers);
  assert.equal(s.shopCount, 1); assert.equal(s.total, 1350 + 590); assert.equal(s.shops[0].seller_id, 'A');
});
test('multi shop takes the cheapest line from each shop', () => {
  const m = multiShop(items, offers);
  assert.equal(m.total, 1350 + 580); assert.equal(m.shopCount, 2);
});
test('multi shop does not exist when an item has no seller', () => {
  assert.equal(multiShop([{ key: 'x', qty: 1 }], { x: [] }), null);
});
test('convenience needs a shop that carries everything and delivers', () => {
  const c = convenience(items, offers);
  assert.equal(c.shops[0].seller_id, 'B'); assert.equal(c.total, 1390 + 580); assert.equal(c.feeKnown, true); assert.equal(c.fee, 0);
});
test('an unpublished delivery fee is never invented', () => {
  const off = JSON.parse(JSON.stringify(offers));
  off.oil[1].delivery_fee = null; off.sugar[0].delivery_fee = null;
  const c = convenience(items, off);
  assert.equal(c.fee, null); assert.equal(c.feeKnown, false); assert.equal(c.total, c.goods);
});
test('a convenience option with unknown fee cannot be called the cheapest', () => {
  const off = JSON.parse(JSON.stringify(offers));
  off.oil[1].delivery_fee = null; off.sugar[0].delivery_fee = null;
  const r = compareBasket(items, off);
  assert.notEqual(r.cheapestKind, 'CONVENIENCE'); assert.equal(r.cheapestKind, 'MULTI');
});
test('saving is single minus multi', () => { assert.equal(compareBasket(items, offers).saving, 10); });
test('no shop delivers everything: no convenience option', () => {
  const off = { oil: [o('A', 'A', 1350, 1)], sugar: [o('A', 'A', 295, 2)] };
  assert.equal(convenience(items, off), null);
});
test('estimated saving only compares against real, dearer alternatives', () => {
  assert.equal(estimatedSaving(1000, [1200, 900, 1100]), 200);
  assert.equal(estimatedSaving(1000, [900]), 0);
  assert.equal(estimatedSaving(1000, []), 0);
});
