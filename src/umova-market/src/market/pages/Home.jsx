import { t } from '../lib/i18n.js';
import React from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import CategorySidebar from '../components/CategorySidebar.jsx';
import MapCard from '../components/MapCard.jsx';
import ProductCard from '../components/ProductCard.jsx';
import InsightsPanel from '../components/InsightsPanel.jsx';
import BasketPanel from '../components/BasketPanel.jsx';
import ComparisonPanel from '../components/ComparisonPanel.jsx';
import { SellerRatings, FrequentPurchased, QuickLinks } from '../components/SmallPanels.jsx';
import FilterBar from '../components/FilterBar.jsx';

export default function Home() {
  const { place } = useStore();
  const { data, error } = useAsync(() => api.search({ lat: place.lat, lng: place.lng, sort: 'PRICE_ASC', limit: 40 }), [place.lat, place.lng]);
  // one card per product (the cheapest shop for it, since the list is sorted by price), then the best-rated four
  const seen = new Set(); const many = (k) => (data?.items || []).filter((x) => x.product_key === k).length > 1;
  const deals = (data?.items || []).filter((i) => (seen.has(i.product_key || i.listing_id) ? false : seen.add(i.product_key || i.listing_id))).sort((a, b) => (b.seller.rating?.avg ?? 0) - (a.seller.rating?.avg ?? 0) || a.price - b.price).slice(0, 4).map((i) => ({ ...i, best: !!i.product_key && many(i.product_key) }));
  return (
    <>
      <FilterBar />
      <div className="grid">
        <aside className="col-left"><CategorySidebar /><MapCard /></aside>
        <main className="col-main">
          <section className="hero">
            <div><h1>{t('Better Choices.')}<br />{t('Lower Costs.')}</h1><Link className="btn orange" to="/search">{t('Start Shopping')}</Link></div>
            <ul className="checks"><li>{t('✔ Compare Total Cost')}</li><li>{t('✔ Trusted Sellers')}</li><li>{t('✔ Verified Reviews')}</li><li>{t('✔ Flexible Delivery')}</li></ul>
          </section>
          <h2 className="sect">{t('Top Deals Near You')} <Link to="/search?sort=PRICE_ASC" className="small">{t('View all')}</Link></h2>
          {error && <p className="warn">{t('We could not load deals right now. Try Search or pick a category.')}</p>}
          <div className="pgrid">{deals.map((d) => <ProductCard key={d.listing_id} item={d} />)}</div>
          {data && deals.length === 0 && <p className="muted">{t('No shops are selling near this location yet. Try another place.')}</p>}
        </main>
        <aside className="col-right"><InsightsPanel /><BasketPanel /></aside>
      </div>
      <div className="bottom"><SellerRatings /><ComparisonPanel /><FrequentPurchased /><QuickLinks /></div>
    </>
  );
}
