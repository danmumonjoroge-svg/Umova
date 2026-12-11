import { t } from '../lib/i18n.js';
import React, { useEffect } from 'react';
import { useParams } from 'react-router-dom';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import Stars from '../components/Stars.jsx';
import ProductCard from '../components/ProductCard.jsx';

export default function Seller() {
  const { id } = useParams();
  const { place } = useStore();
  useEffect(() => { api.logView(id); }, [id]);
  const { data: s, error } = useAsync(() => api.seller(id, place), [id]);
  const { data: l } = useAsync(() => api.sellerListings(id, {}), [id]);
  const { data: r } = useAsync(() => api.sellerReviews(id), [id]);
  if (error) return <p className="warn pad">{t('This shop is not available.')}</p>;
  if (!s) return <p className="muted pad">{t('Loading…')}</p>;
  return (
    <main className="page">
      <h1>{s.name}</h1>
      <p className="muted">{s.business_type} · {s.town}{s.distance_km != null ? ` · ${s.distance_km} km (straight line)` : ''}</p>
      <p><Stars avg={s.rating?.avg} count={s.rating?.count} /></p>
      <p className="small">{s.collection && t('✔ Collection') + '  '}{s.delivery && (s.delivery_fee === 0 ? t('✔ Free delivery') : s.delivery_fee > 0 ? t('✔ Delivery KES {n}', { n: s.delivery_fee }) : t('✔ Delivery (fee agreed with the shop)'))}</p>
      <h2>{t('Products')}</h2><div className="pgrid">{(l?.items || []).map((i) => <ProductCard key={i.listing_id} item={i} />)}</div>
      <h2>{t('Verified reviews')}</h2>
      {(r?.items || []).length === 0 ? <p className="muted small">{t('No reviews yet.')}</p> : r.items.map((v, i) => <blockquote key={i}><Stars avg={v.overall} /> {v.comment}{v.reply && <p className="small muted">{t('Shop reply')}: {v.reply}</p>}</blockquote>)}
    </main>
  );
}
