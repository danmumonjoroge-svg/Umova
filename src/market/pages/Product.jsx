import { t } from '../lib/i18n.js';
import React, { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import { kes, ago } from '../lib/format.js';
import Stars from '../components/Stars.jsx';
import ProductCard from '../components/ProductCard.jsx';

export default function Product() {
  const { id } = useParams();
  const { place, add } = useStore();
  const [qty, setQty] = useState(1);
  const { data: p, error } = useAsync(() => api.listing(id, place), [id]);
  if (error) return <p className="warn pad">{t('This product is no longer available.')} <Link to="/search">{t('Back to search')}</Link></p>;
  if (!p) return <p className="muted pad">{t('Loading…')}</p>;
  const price = (p.tiers || []).filter((t) => qty >= t.min_qty).sort((a, b) => a.unit_price - b.unit_price)[0]?.unit_price ?? p.price;
  return (
    <main className="page">
      <h1>{p.title}</h1>
      {p.image_url && <img className="pphoto" src={p.image_url} alt={p.title} />}
      <p className="muted">{[p.brand, p.pack_size].filter(Boolean).join(' · ')}</p>
      <p className="big">{kes(Math.min(price, p.price))} <span className="muted small">{t('each')}</span></p>
      <p className="muted tiny">{t('Price updated')} {ago(p.price_updated_at)}. The price you see at checkout is the price you pay.</p>
      {(p.tiers || []).length > 0 && <table className="tiers"><caption>{t('Bulk prices')}</caption><tbody>{p.tiers.map((t) => <tr key={t.min_qty}><td>{t.min_qty}+</td><td>{kes(t.unit_price)}</td><td className="muted small">{t.kind}</td></tr>)}</tbody></table>}
      <p>{t('Sold by')} <Link to={`/shop/${p.seller.id}`}>{p.seller.name}</Link> · <Stars avg={p.seller.rating?.avg} count={p.seller.rating?.count} /> {p.distance_km != null && <span className="muted small">· {p.distance_km} km (straight line)</span>}</p>
      <p className="small">{p.seller.collection && t('✔ Collection') + ' '}{p.seller.delivery && t('✔ Delivery by the shop')}</p>
      <div className="row gap"><label>{t('Quantity')} <input type="number" min={p.min_qty || 1} value={qty} onChange={(e) => setQty(Math.max(p.min_qty || 1, Number(e.target.value) || 1))} className="qty" /></label>
        <button className="btn green" onClick={() => add(p, qty)}>{t('🛒 Add to Cart')}</button></div>
      {(p.also_sold_by || []).length > 0 && <><h2>{t('Also sold by')}</h2><div className="pgrid">{p.also_sold_by.map((i) => <ProductCard key={i.listing_id} item={i} />)}</div></>}
    </main>
  );
}
