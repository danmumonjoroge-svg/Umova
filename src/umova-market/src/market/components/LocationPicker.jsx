import { t } from '../lib/i18n.js';
import React, { useState } from 'react';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';

// Manual location first (spec 6.1): GPS is only used when the shopper presses the button; refusing it breaks nothing.
export default function LocationPicker({ onDone }) {
  const { setPlace } = useStore();
  const [q, setQ] = useState('');
  const [msg, setMsg] = useState('');
  const { data } = useAsync(() => api.places(q), [q]);
  const pick = (p) => { setPlace({ name: p.name, lat: Number(p.lat), lng: Number(p.lng) }); onDone(); };
  const gps = () => {
    if (!navigator.geolocation) return setMsg(t('Your browser cannot share a location. Pick a place from the list.'));
    navigator.geolocation.getCurrentPosition(
      (g) => { setPlace({ name: 'Near me', lat: +g.coords.latitude.toFixed(3), lng: +g.coords.longitude.toFixed(3) }); onDone(); },
      () => setMsg(t('Location was not shared. Pick a place from the list instead.')));
  };
  return (
    <div className="popover" role="dialog" aria-label={t('Choose your location')}>
      <input autoFocus placeholder={t('Town or area, e.g. Westlands')} value={q} onChange={(e) => setQ(e.target.value)} aria-label={t('Find a place')} />
      <ul>{(data || []).map((p) => <li key={p.name}><button onClick={() => pick(p)}>{p.name} <span className="muted small">{p.county}</span></button></li>)}</ul>
      <button className="link" onClick={gps}>{t('Use my current location')}</button>
      {msg && <p className="small warn">{msg}</p>}
    </div>
  );
}
