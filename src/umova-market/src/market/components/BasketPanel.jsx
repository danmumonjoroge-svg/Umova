import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { useStore } from '../lib/store.jsx';
import { kes } from '../lib/format.js';

export default function BasketPanel() {
  const { basket, subtotal, shopCount, count } = useStore();
  return (
    <section className="card" aria-label={t('Your basket')}>
      <h2>{t('Your Basket ({n} items)', { n: count })}</h2>
      {basket.length === 0 ? <p className="muted small">{t('Your basket is empty. Add something from Top Deals.')}</p> : (
        <ul className="plainlist">{basket.map((l) => <li key={l.listing_id} className="row"><span>{l.title}</span><span className="muted small">{kes(l.unit_price)} x{l.qty}</span></li>)}</ul>
      )}
      {basket.length > 0 && <p className="row strong"><span>{t('Subtotal')} <span className="muted small">(from {shopCount} {shopCount === 1 ? 'shop' : 'shops'})</span></span><span>{kes(subtotal)}</span></p>}
      <Link className="btn orange wide" to="/basket">{t('View Basket')}</Link>
    </section>
  );
}
