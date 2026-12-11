import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import { compareBasket } from '../lib/compare.js';
import { kes } from '../lib/format.js';

export function useComparison() {
  const { basket, place } = useStore();
  const key = basket.map((l) => l.key + ':' + l.qty).join(',');
  const s = useAsync(async () => {
    const items = [...new Map(basket.filter((l) => l.key).map((l) => [l.key, { key: l.key, qty: l.qty }])).values()];
    if (!items.length) return null;
    const offers = await api.offers(items, place);
    return { items, offers, result: compareBasket(items, offers) };
  }, [key, place.lat, place.lng]);
  return s;
}

export default function ComparisonPanel({ compact }) {
  const { data, loading } = useComparison();
  const r = data?.result;
  const shopsLabel = (o) => (o.shops.length === 1 ? o.shops[0].seller_name : t('{n} shops', { n: o.shopCount }));
  return (
    <section className="card comparison" aria-label={t('Shop comparison for your list')}>
      <h2>{t('Shop Comparison for Your List')}</h2>
      {!r ? <p className="muted small">{loading ? t('Comparing…') : t('Add items to your basket to compare shops.')}</p> : (
        <div className="options">
          <div className={'opt' + (r.cheapestKind === 'SINGLE' ? ' best' : '')}><h3>{t('One Shop')}</h3>{r.single ? <><p className="amt">{kes(r.single.total)}</p><p className="small">{shopsLabel(r.single)}</p><p className="muted tiny">{t('Pickup · 1 location')}</p></> : <p className="muted small">{t('No single shop has everything.')}</p>}</div>
          <div className={'opt' + (r.cheapestKind === 'MULTI' ? ' best' : '')}><h3>{t('Multiple Shops')}</h3>{r.multi ? <><p className="amt">{kes(r.multi.total)}</p><p className="small">{t('{n} shops', { n: r.multi.shopCount })}</p><p className="muted tiny">{r.multi.locations} {t(r.multi.locations === 1 ? 'location' : 'locations')}</p></> : <p className="muted small">{t('Not every item is on sale.')}</p>}</div>
          <div className="opt"><h3>{t('Best Convenience')}</h3>{r.convenience ? <><p className="amt">{kes(r.convenience.total)}{!r.convenience.feeKnown && <small> {t('+ delivery')}</small>}</p><p className="small">{r.convenience.shops[0].seller_name}</p>
            <p className="muted tiny">{r.convenience.feeKnown ? (r.convenience.fee === 0 ? t('Free delivery') : t('Delivery {fee} included', { fee: kes(r.convenience.fee) })) : t('Delivery fee agreed with the shop')}</p></> : <p className="muted small">{t('No shop delivers everything.')}</p>}</div>
        </div>
      )}
      {!compact && <Link className="small" to="/basket">{t('Open basket')}</Link>}
    </section>
  );
}
