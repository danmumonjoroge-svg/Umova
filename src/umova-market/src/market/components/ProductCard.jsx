import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { kes, ago } from '../lib/format.js';
import { useStore } from '../lib/store.jsx';
import Stars from './Stars.jsx';

const EMOJI = { groceries: '🧴', hardware: '🔨', electronics: '📱', fashion: '👕', home: '🏠', health: '💊' };
export default function ProductCard({ item }) {
  const { add } = useStore();
  return (
    <article className="pcard">
      {item.best && <span className="ribbon">{t('Best Price')}</span>}
      <Link to={`/product/${item.listing_id}`} className="pimg" aria-label={item.title}>{item.image_url ? <img src={item.image_url} alt="" /> : <span aria-hidden>{EMOJI[item.category] || '📦'}</span>}</Link>
      <h3><Link to={`/product/${item.listing_id}`}>{item.title}</Link></h3>
      <p className="price">{kes(item.price)}{item.bulk && <small className="bulk">{t('Bulk from {n}:', { n: item.bulk.min_qty })} {kes(item.bulk.unit_price)}</small>}</p>
      <p className="shop"><Link to={`/shop/${item.seller.id}`}>{item.seller.name}</Link>{item.distance_km != null && <span className="muted small"> · {item.distance_km} km</span>}</p>
      <p><Stars avg={item.seller.rating?.avg} count={item.seller.rating?.count} /></p>
      {item.price_updated_at && <p className="muted tiny">{t('Price updated')} {ago(item.price_updated_at)}</p>}
      <button className="btn green wide" onClick={() => add(item)}>{t('🛒 Add to Cart')}</button>
    </article>
  );
}
