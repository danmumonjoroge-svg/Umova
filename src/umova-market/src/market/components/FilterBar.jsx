import { t } from '../lib/i18n.js';
import React, { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { api } from '../api/index.js';

export default function FilterBar({ value = {}, onChange }) {
  const nav = useNavigate();
  const [f, setF] = useState({ radiusKm: 5, ...value });
  const [types, setTypes] = useState([]);
  const [more, setMore] = useState(false);
  useEffect(() => { api.businessTypes().then(setTypes).catch(() => setTypes([])); }, []);
  const set = (k, v) => setF((x) => ({ ...x, [k]: v === '' ? undefined : v }));
  const run = () => (onChange ? onChange(f) : nav('/search?' + new URLSearchParams(Object.entries(f).filter(([, v]) => v != null && v !== '').map(([k, v]) => [k, String(v)]))));
  const price = f.priceRange || '';
  const setPrice = (v) => { const [a, b] = v ? v.split('-') : []; setF((x) => ({ ...x, priceRange: v || undefined, minPrice: a ? Number(a) : undefined, maxPrice: b ? Number(b) : undefined })); };
  return (
    <section className="filterbar" aria-label={t('Filters')}>
      <label className="pill"><span className="sr">{t('Distance')}</span>
        <select value={f.radiusKm ?? ''} onChange={(e) => set('radiusKm', e.target.value ? Number(e.target.value) : '')}>
          <option value="">{t('Any distance')}</option><option value="2">{t('Within 2 km')}</option><option value="5">{t('Within 5 km')}</option><option value="10">{t('Within 10 km')}</option><option value="25">{t('Within 25 km')}</option></select></label>
      <label className="pill"><span className="sr">{t('Business type')}</span>
        <select value={f.businessType ?? ''} onChange={(e) => set('businessType', e.target.value)}><option value="">{t('Business Type')}</option>{types.map((t) => <option key={t}>{t}</option>)}</select></label>
      <label className="pill"><span className="sr">{t('Price range')}</span>
        <select value={price} onChange={(e) => setPrice(e.target.value)}><option value="">{t('Price Range')}</option><option value="0-500">{t('Under 500')}</option><option value="500-1500">500 – 1,500</option><option value="1500-10000000">{t('Over 1,500')}</option></select></label>
      <label className="pill"><span className="sr">{t('Rating')}</span>
        <select value={f.minRating ?? ''} onChange={(e) => set('minRating', e.target.value ? Number(e.target.value) : '')}><option value="">{t('Rating')}</option><option value="4.5">{t('4.5 ★ and up')}</option><option value="4">{t('4 ★ and up')}</option><option value="3">{t('3 ★ and up')}</option></select></label>
      <label className="pill"><span className="sr">{t('Shop name')}</span>
        <input placeholder={t('Shop Name')} value={f.shop ?? ''} onChange={(e) => set('shop', e.target.value)} /></label>
      <button className="pill" onClick={() => setMore(!more)} aria-expanded={more}>{t('More Filters ▾')}</button>
      <button className="btn orange" onClick={run}>{t('Search')}</button>
      {more && (
        <div className="more">
          <label>{t('Buying as')} <select value={f.purchaseType ?? 'ANY'} onChange={(e) => set('purchaseType', e.target.value)}><option value="ANY">{t('Any')}</option><option value="RETAIL">{t('Retail')}</option><option value="BULK">{t('Bulk')}</option><option value="WHOLESALE">{t('Wholesale')}</option></select></label>
          <label>{t('Sort')} <select value={f.sort ?? 'RELEVANCE'} onChange={(e) => set('sort', e.target.value)}><option value="RELEVANCE">{t('Best match')}</option><option value="PRICE_ASC">{t('Price: low to high')}</option><option value="PRICE_DESC">{t('Price: high to low')}</option><option value="DISTANCE">{t('Nearest')}</option><option value="RATING">{t('Best rated')}</option></select></label>
        </div>
      )}
    </section>
  );
}
