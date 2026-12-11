import React, { createContext, useContext, useEffect, useMemo, useState, useCallback } from 'react';

const Ctx = createContext(null);
const safe = {
  get: (k, d) => { try { const v = localStorage.getItem(k); return v ? JSON.parse(v) : d; } catch { return d; } },
  set: (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* storage can be blocked */ } },
};
export const DEFAULT_PLACE = { name: 'Nairobi', lat: -1.2864, lng: 36.8172 };

export function StoreProvider({ children }) {
  // basket line: { listing_id, key, title, seller_id, seller_name, unit_price, qty, min_qty }
  const [basket, setBasket] = useState(() => safe.get('um.basket', []));
  const [place, setPlaceState] = useState(() => safe.get('um.place', DEFAULT_PLACE));
  useEffect(() => safe.set('um.basket', basket), [basket]);
  const setPlace = useCallback((p) => { setPlaceState(p); safe.set('um.place', p); }, []);

  const add = useCallback((card, qty = 1) => setBasket((b) => {
    const q = Math.max(card.min_qty || 1, qty);
    const i = b.findIndex((l) => l.listing_id === card.listing_id);
    if (i >= 0) return b.map((l, j) => (j === i ? { ...l, qty: l.qty + q } : l));
    return [...b, { listing_id: card.listing_id, key: card.product_key, title: card.title, seller_id: card.seller.id, seller_name: card.seller.name, unit_price: card.price, qty: q, min_qty: card.min_qty || 1 }];
  }), []);
  const setQty = useCallback((id, qty) => setBasket((b) => b.flatMap((l) => (l.listing_id !== id ? [l] : qty <= 0 ? [] : [{ ...l, qty }]))), []);
  const remove = useCallback((id) => setBasket((b) => b.filter((l) => l.listing_id !== id)), []);
  const clear = useCallback(() => setBasket([]), []);

  const value = useMemo(() => {
    const shops = new Set(basket.map((l) => l.seller_id));
    return { basket, add, setQty, remove, clear, place, setPlace, count: basket.reduce((a, l) => a + 1, 0),
      subtotal: basket.reduce((a, l) => a + l.unit_price * l.qty, 0), shopCount: shops.size };
  }, [basket, place, add, setQty, remove, clear, setPlace]);
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}
export const useStore = () => useContext(Ctx);
