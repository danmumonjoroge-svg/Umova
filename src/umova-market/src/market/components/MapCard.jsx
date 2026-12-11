import { t } from '../lib/i18n.js';
import React, { useState } from 'react';
import { Link } from 'react-router-dom';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';

// Spec 15: the map must never be required. This card shows a schematic of nearby shops (straight-line distance) and a plain list;
// a real map (MapLibre + OSM tiles) can replace <Schematic/> later without touching the list.
function Schematic({ shops, place }) {
  const pts = shops.filter((s) => s.pin);
  const W = 220, H = 120;
  const lat = pts.map((s) => s.pin.lat).concat(place.lat), lng = pts.map((s) => s.pin.lng).concat(place.lng);
  const a = Math.min(...lat), b = Math.max(...lat), c = Math.min(...lng), d = Math.max(...lng);
  const x = (v) => 12 + ((v - c) / (d - c || 1)) * (W - 24), y = (v) => H - 12 - ((v - a) / (b - a || 1)) * (H - 24);
  return (
    <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={t('Shops near you, schematic')} className="schematic">
      <rect width={W} height={H} rx="8" fill="#e8f1ea" />
      <path d={`M0 ${H * 0.6} C 60 ${H * 0.4}, 140 ${H * 0.8}, ${W} ${H * 0.5}`} stroke="#fff" strokeWidth="5" fill="none" />
      {pts.map((s) => <circle key={s.id} cx={x(s.pin.lng)} cy={y(s.pin.lat)} r="5" fill="#F58220"><title>{s.name}</title></circle>)}
      <circle cx={x(place.lng)} cy={y(place.lat)} r="6" fill="#1F6B45" stroke="#fff" strokeWidth="2"><title>{t('You')}</title></circle>
    </svg>
  );
}

export default function MapCard() {
  const { place } = useStore();
  const [view, setView] = useState('map');
  const { data, error } = useAsync(() => api.nearby(place, 25), [place.lat, place.lng]);
  const shops = (data?.items || data || []).slice?.(0, 5) || [];
  return (
    <section className="card mapcard" aria-label={t('Shops on a map')}>
      <div className="seg" role="tablist"><button role="tab" aria-selected={view === 'map'} onClick={() => setView('map')}>{t('Map')}</button><button role="tab" aria-selected={view === 'list'} onClick={() => setView('list')}>{t('List')}</button></div>
      {view === 'map' && !error && shops.some((s) => s.pin) ? <Schematic shops={shops} place={place} /> : (
        <ul className="plainlist">{error ? <li className="muted small">{t('The map is not available. Browse shops from the list instead.')}</li> : shops.map((s) => (
          <li key={s.id}><Link to={`/shop/${s.id}`}>{s.name}</Link> <span className="muted small">{s.town}{s.distance_km != null ? ` · ${s.distance_km} km` : ''}</span></li>))}</ul>
      )}
      <Link className="btn ghost wide" to="/search?radiusKm=10">{t('📍 Search in Map')}</Link>
    </section>
  );
}
