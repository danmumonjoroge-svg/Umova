import { t } from '../lib/i18n.js';
import React from 'react';
import { useSearchParams } from 'react-router-dom';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import FilterBar from '../components/FilterBar.jsx';
import ProductCard from '../components/ProductCard.jsx';
import CategorySidebar from '../components/CategorySidebar.jsx';

export default function Search() {
  const [sp, setSp] = useSearchParams();
  const { place } = useStore();
  const num = (k) => (sp.get(k) ? Number(sp.get(k)) : undefined);
  const f = { q: sp.get('q') || undefined, category: sp.get('category') || undefined, businessType: sp.get('businessType') || undefined, shop: sp.get('shop') || undefined,
    minPrice: num('minPrice'), maxPrice: num('maxPrice'), minRating: num('minRating'), radiusKm: num('radiusKm'), sort: sp.get('sort') || 'RELEVANCE', purchaseType: sp.get('purchaseType') || 'ANY', lat: place.lat, lng: place.lng };
  const { data, error, loading } = useAsync(() => api.search(f), [sp.toString(), place.lat, place.lng]);
  const apply = (v) => setSp(Object.fromEntries(Object.entries(v).filter(([k, x]) => x != null && x !== '' && k !== 'priceRange').map(([k, x]) => [k, String(x)])));
  return (
    <>
      <FilterBar value={f} onChange={apply} />
      <div className="grid two">
        <aside className="col-left"><CategorySidebar active={f.category} /></aside>
        <main className="col-main">
          <h1 className="h1s">{f.q ? t('Results for “{q}”', { q: f.q }) : t('Browse products')} {data && <span className="muted small">({data.total})</span>}</h1>
          {loading && <p className="muted">{t('Searching…')}</p>}
          {error && <p className="warn">{t('Search is not available right now. Please try again.')}</p>}
          <div className="pgrid">{(data?.items || []).map((i) => <ProductCard key={i.listing_id} item={i} />)}</div>
          {data && data.items.length === 0 && <p className="muted">{t('Nothing matches. Try fewer filters or a wider distance.')}</p>}
        </main>
      </div>
    </>
  );
}
