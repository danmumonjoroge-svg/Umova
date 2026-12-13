// src/pos-erp/components/network/NetOrderMap.jsx
//
// One business order on a map: where the goods leave from and where they should arrive, both chosen from the businesses' own saved places.
// The supplier chooses the dispatch place; the buyer chooses the arrival place. The other business's map pin is shown only while the order is live
// (the database decides). No live vehicle tracking: B2B drivers are not app users. Distances are straight lines; the road figure is an estimate.
import React, { useState } from 'react';
import { MapPin } from 'lucide-react';
import { fieldClass } from '../workspace/Sheet';
import { Field, useLoad } from './networkKit';
import { networkService } from '../../services/networkService';
import { mapNetworkError } from '../../utils/networkHelpers';
import { directionsUrl, formatKm, validPoint } from '../../utils/mapKit';
import GeoMap from '../market/GeoMap';

export default function NetOrderMap({ order, side, canAct, online }) {
  const map = useLoad(() => networkService.orderMap(order.order_id), [order.order_id, order.status]);
  const mine = useLoad(() => (canAct ? networkService.myLocations() : Promise.resolve([])), [canAct]);
  const [err, setErr] = useState(null), [busy, setBusy] = useState(false);
  const d = map.data;
  if (!d) return map.error ? <p className="mt-2 text-[12px] text-[#9A3B2E]" role="alert">{mapNetworkError(map.error).message}</p> : null;
  const supplier = side === 'SUPPLIER';
  const own = supplier ? d.dispatch : d.receive;
  const places = (Array.isArray(mine.data) ? mine.data : []).filter((x) => x.is_active !== false);
  const choose = async (id) => {
    setBusy(true); setErr(null);
    try { await networkService.setOrderPlace(order.order_id, supplier ? 'DISPATCH' : 'RECEIVE', id || null); await map.reload(); } catch (e) { setErr(mapNetworkError(e)); } finally { setBusy(false); }
  };
  const markers = [];
  if (validPoint(d.dispatch)) markers.push({ id: 'from', kind: 'branch', lat: d.dispatch.lat, lng: d.dispatch.lng, label: supplier ? 'Leaves from: my place' : 'Leaves from' });
  if (validPoint(d.receive)) markers.push({ id: 'to', kind: 'drop', lat: d.receive.lat, lng: d.receive.lng, label: supplier ? 'Arrives at' : 'Arrives at: my place' });
  const line = markers.length === 2 ? [{ id: 'trip', points: [d.dispatch, d.receive] }] : [];
  const hidden = [d.dispatch, d.receive].some((x) => x?.pin_hidden);
  return (
    <section className="mb-3" aria-label="Order on a map" data-netmap>
      <details>
        <summary className="cursor-pointer text-[13px] font-bold text-[#1F6B45] min-h-[44px] flex items-center gap-2"><MapPin size={15} /> Order on a map</summary>
        {canAct && online !== false && order.status !== 'RECEIVED' && (
          <Field label={supplier ? 'The goods leave from' : 'The goods should arrive at'} hint={places.length ? undefined : 'Add a place with its map pin in My Business Profile first.'}>
            <select className={fieldClass} disabled={busy || !places.length} value={own?.location_id || ''} onChange={(e) => choose(e.target.value)} aria-label={supplier ? 'Dispatch place' : 'Arrival place'}>
              <option value="">Not chosen</option>{places.map((x) => <option key={x.id} value={x.id}>{x.label}{x.town ? ` — ${x.town}` : ''}</option>)}
            </select>
          </Field>)}
        {err && <p className="text-[12px] text-[#9A3B2E]" role="alert">{err.message}</p>}
        {markers.length > 0 && <GeoMap label="Order route on a map" markers={markers} lines={line} fit height={200} fallback={null} />}
        <ul className="text-[12px] text-[#4B5646] mb-1">
          {d.dispatch && <li>Leaves from: <b>{d.dispatch.label}</b>{d.dispatch.town ? ` — ${d.dispatch.town}` : ''}{d.dispatch.address ? `, ${d.dispatch.address}` : ''}{validPoint(d.dispatch) && <> · <a className="underline" href={directionsUrl(d.dispatch)} target="_blank" rel="noreferrer">Directions</a></>}</li>}
          {d.receive && <li>Arrives at: <b>{d.receive.label}</b>{d.receive.town ? ` — ${d.receive.town}` : ''}{d.receive.address ? `, ${d.receive.address}` : ''}{validPoint(d.receive) && <> · <a className="underline" href={directionsUrl(d.receive)} target="_blank" rel="noreferrer">Directions</a></>}</li>}
        </ul>
        {d.straight_km != null && <p className="text-[12px] text-[#4B5646]" role="status">About {formatKm(d.straight_km)} in a straight line, about {formatKm(d.road_km_estimate)} by road (estimate).</p>}
        {hidden && <p className="text-[11px] text-[#6B7566]">The other business's map pin appears once the order is confirmed, and is hidden again when the order is closed.</p>}
        {!d.dispatch && !d.receive && <p className="text-[12px] text-[#6B7566]">No places chosen for this order yet.</p>}
        {d.trips?.length > 0 && <p className="text-[11px] text-[#6B7566]">Trips: {d.trips.map((t) => `#${t.no} ${t.vehicle} (${String(t.status).toLowerCase().replace(/_/g, ' ')})`).join('; ')}. The map does not follow the vehicle live.</p>}
      </details>
    </section>
  );
}
