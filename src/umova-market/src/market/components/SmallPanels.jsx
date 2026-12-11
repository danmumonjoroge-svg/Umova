import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/index.js';
import { useAsync } from '../lib/useAsync.js';
import Stars from './Stars.jsx';

export function SellerRatings() {
  const { data } = useAsync(() => api.search({ sort: 'RATING', limit: 1 }), []);
  const s = data?.items?.[0]?.seller;
  return (
    <section className="card" aria-label={t('Umova Seller Ratings')}><h2>{t('Umova Seller Ratings')}</h2>
      {s ? <><p className="strong"><Link to={`/shop/${s.id}`}>{s.name}</Link></p><p className="big small-big"><Stars avg={s.rating?.avg} /> <span className="muted">/5</span></p><p className="muted small">{s.rating?.count} {t('verified reviews')}</p></> : <p className="muted small">{t('Ratings appear after verified purchases.')}</p>}
      <p className="tiny muted">{t('Only shoppers who completed an order can review.')}</p>
    </section>
  );
}
export function FrequentPurchased() {
  const { data } = useAsync(() => api.insights(), []);
  const f = data?.frequent_products || [];
  return (
    <section className="card" aria-label={t('Frequently Purchased')}><h2>{t('Frequently Purchased')}</h2>
      {f.length === 0 ? <p className="muted small">{t('Your regular items will show here.')}</p> : <ul className="plainlist">{f.slice(0, 3).map((p) => <li key={p.title} className="row"><span>{p.title}</span><span className="muted small">{p.times} {t('times')}</span></li>)}</ul>}
    </section>
  );
}
export function QuickLinks() {
  return (
    <section className="card" aria-label={t('Quick Links')}><h2>{t('Quick Links')}</h2>
      <ul className="plainlist qlinks"><li><Link to="/orders">{t('📦 My Orders')}</Link></li><li><Link to="/orders?review=1">{t('⭐ My Reviews')}</Link></li><li><Link to="/account">{t('📍 My Addresses')}</Link></li>
        <li><Link to="/account#support">{t('🎧 Customer Support')}</Link></li><li><Link to="/account#help">{t('❓ Help & FAQs')}</Link></li></ul>
    </section>
  );
}
