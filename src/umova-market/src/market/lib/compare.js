// Basket comparison (spec section 13). Pure functions, no I/O.
// items:  [{ key, qty }]
// offers: { [key]: [{ listing_id, seller_id, seller_name, town, unit_price, line_total, collection, delivery, delivery_fee, distance_km }] }
// A transport/delivery charge that the shop has not published (null) is NEVER invented: it is reported as unknown.
const sum = (a) => a.reduce((x, y) => x + y, 0);
const r2 = (n) => Math.round(n * 100) / 100;

function sellersCarryingAll(items, offers) {
  if (!items.length) return [];
  const per = items.map((it) => new Map((offers[it.key] || []).map((o) => [o.seller_id, o])));
  const ids = [...per[0].keys()].filter((id) => per.every((m) => m.has(id)));
  return ids.map((id) => ({ id, lines: per.map((m, i) => ({ key: items[i].key, ...m.get(id) })) }));
}

export function singleShop(items, offers) {
  const cands = sellersCarryingAll(items, offers).map((c) => ({ ...c, goods: r2(sum(c.lines.map((l) => l.line_total))) }));
  if (!cands.length) return null;
  cands.sort((a, b) => a.goods - b.goods);
  const best = cands[0];
  const first = best.lines[0];
  return {
    kind: 'SINGLE', total: best.goods, shops: [{ seller_id: best.id, seller_name: first.seller_name, town: first.town, lines: best.lines }],
    shopCount: 1, locations: 1, fee: null, feeKnown: false,
  };
}

export function multiShop(items, offers) {
  if (!items.length) return null;
  const bySeller = new Map();
  for (const it of items) {
    const list = (offers[it.key] || []).slice().sort((a, b) => a.line_total - b.line_total);
    if (!list.length) return null; // an item nobody can supply: this option does not exist
    const o = list[0];
    if (!bySeller.has(o.seller_id)) bySeller.set(o.seller_id, { seller_id: o.seller_id, seller_name: o.seller_name, town: o.town, lines: [] });
    bySeller.get(o.seller_id).lines.push({ key: it.key, ...o });
  }
  const shops = [...bySeller.values()];
  const towns = new Set(shops.map((s) => s.town || s.seller_id));
  return { kind: 'MULTI', total: r2(sum(shops.flatMap((s) => s.lines.map((l) => l.line_total)))), shops, shopCount: shops.length, locations: towns.size, fee: null, feeKnown: false };
}

// Convenience: everything from ONE shop that delivers. Free delivery wins ties; a delivery fee the shop did not publish is shown as "agreed with the shop", not guessed.
export function convenience(items, offers) {
  const cands = sellersCarryingAll(items, offers)
    .filter((c) => c.lines[0].delivery)
    .map((c) => {
      const goods = r2(sum(c.lines.map((l) => l.line_total)));
      const fee = c.lines[0].delivery_fee ?? null;
      return { ...c, goods, fee, feeKnown: fee !== null };
    });
  if (!cands.length) return null;
  cands.sort((a, b) => (a.goods + (a.fee ?? 0)) - (b.goods + (b.fee ?? 0)) || (b.feeKnown - a.feeKnown));
  const b = cands[0];
  const f = b.lines[0];
  return {
    kind: 'CONVENIENCE', total: r2(b.goods + (b.fee ?? 0)), goods: b.goods, fee: b.fee, feeKnown: b.feeKnown,
    shops: [{ seller_id: b.id, seller_name: f.seller_name, town: f.town, lines: b.lines }], shopCount: 1, locations: 0,
  };
}

export function compareBasket(items, offers) {
  const s = singleShop(items, offers), m = multiShop(items, offers), c = convenience(items, offers);
  const known = [s, m, c].filter((x) => x && (x.kind !== 'CONVENIENCE' || x.feeKnown));
  const cheapest = known.length ? known.reduce((a, b) => (b.total < a.total ? b : a)) : null;
  return { single: s, multi: m, convenience: c, cheapestKind: cheapest ? cheapest.kind : null,
    saving: s && m ? r2(s.total - m.total) : null };
}

// What the shopper can be shown as "you could save": only against a real alternative, never a made-up reference price.
export function estimatedSaving(chosenTotal, alternatives) {
  const valid = alternatives.filter((x) => typeof x === 'number' && x >= chosenTotal);
  if (!valid.length) return 0;
  return r2(Math.max(...valid) - chosenTotal);
}
