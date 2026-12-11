import React, { useState } from 'react';
import { t } from '../lib/i18n.js';
import { api } from '../api/index.js';
import { useAsync } from '../lib/useAsync.js';
import Stars from './Stars.jsx';

export const VEHICLES = { BODA: 'Motorbike (boda)', TUKTUK: 'Tuk-tuk', CAR: 'Car', PICKUP: 'Pickup', VAN: 'Van', LORRY: 'Lorry' };

// Approved (vetted) transporters near the SHOP, nearest first. The phone number is not shown here: it is given once you have chosen.
export default function TransporterPicker({ sellerId, value, onPick }) {
  const [vehicle, setVehicle] = useState('');
  const { data, error, loading } = useAsync(() => api.findTransporters(sellerId, { vehicle: vehicle || undefined }), [sellerId, vehicle]);
  const items = data?.items || [];
  return (
    <div className="tpick">
      <p className="small muted">{t('Transporters are checked by Umova Market before they are listed. Distance is from the shop, in a straight line. You agree the transport price directly with the transporter; Umova Market does not set it.')}</p>
      <label className="small">{t('Vehicle')} <select value={vehicle} onChange={(e) => setVehicle(e.target.value)}><option value="">{t('Any')}</option>{Object.entries(VEHICLES).map(([k, v]) => <option key={k} value={k}>{t(v)}</option>)}</select></label>
      {loading && <p className="muted small">{t('Loading…')}</p>}
      {error && <p className="warn small">{t('Transporters could not be loaded. Choose collection or delivery by the shop instead.')}</p>}
      {data && items.length === 0 && <p className="muted small">{t('No approved transporter is near this shop yet.')}</p>}
      <ul className="plainlist">{items.map((x) => (
        <li key={x.transporter_id}>
          <label className={'tcard' + (value === x.transporter_id ? ' on' : '')}>
            <input type="radio" name={'t' + sellerId} checked={value === x.transporter_id} onChange={() => onPick(x.transporter_id)} />
            <span><b>{x.name}</b> · {t(VEHICLES[x.vehicle_type] || x.vehicle_type)} · <span className="reg">{x.vehicle_reg}</span><br />
              <Stars avg={x.rating?.avg} count={x.rating?.count} /> <span className="muted small">{x.distance_km != null ? `· ${x.distance_km} km ${t('from the shop')}` : x.base_town ? `· ${x.base_town}` : ''}{x.load_kg ? ` · ${t('up to {n} kg', { n: x.load_kg })}` : ''}</span></span>
          </label>
        </li>))}</ul>
    </div>
  );
}
