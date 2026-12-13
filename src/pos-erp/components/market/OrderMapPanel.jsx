// src/pos-erp/components/market/OrderMapPanel.jsx
// One order on a map for the shop: my shop, the place the shopper asked for, and the vehicle while the goods are on the way.
// The shopper's place is shown to the shop that owns THIS order only (the database decides). Sharing my vehicle's location works only while this
// page stays open on a phone with its screen on; background tracking needs the Android app.
import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Navigation } from 'lucide-react';
import { marketService } from '../../services/marketService';
import { mapMarketError } from '../../utils/marketHelpers';
import { ageText, directionsUrl, formatKm, startSharing, validPoint } from '../../utils/mapKit';
import { ghostBtn, primaryBtn } from '../network/networkKit';
import GeoMap from './GeoMap';

export default function OrderMapPanel({ order }) {
  const [d, setD] = useState(null), [err, setErr] = useState(''), [on, setOn] = useState(false), [msg, setMsg] = useState('');
  const stop = useRef(null);
  const load = useCallback(() => marketService.orderMap(order.order_id).then((r) => { setD(r); setErr(''); }, (e) => setErr(mapMarketError(e).message)), [order.order_id, order.status]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { if (!d || !['DISPATCHED', 'COLLECTED'].includes(d.status)) return undefined; const id = setInterval(load, 20000); return () => clearInterval(id); }, [d?.status, load]);   // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => () => { if (stop.current) stop.current(); }, []);
  if (err) return <p className="mt-2 text-[12px] text-[#9A3B2E]">{err}</p>;
  if (!d) return <p className="mt-2 text-[12px] text-[#8B8766]">Loading the map…</p>;
  const c = d.courier;
  const markers = [];
  if (validPoint(d.shop_pin)) markers.push({ id: 'shop', kind: 'shop', lat: d.shop_pin.lat, lng: d.shop_pin.lng, label: 'My shop' });
  if (validPoint(d.delivery_pin)) markers.push({ id: 'drop', kind: 'drop', lat: d.delivery_pin.lat, lng: d.delivery_pin.lng, label: 'Shopper\'s place' });
  if (c && validPoint(c)) markers.push({ id: 'courier', kind: 'courier', lat: c.lat, lng: c.lng, label: d.fulfilment === 'TRANSPORTER' ? 'The transporter' : 'My vehicle' });
  const begin = () => {
    setMsg('');
    stop.current = startSharing((lat, lng, acc) => marketService.shareLocation(order.order_id, lat, lng, acc), { onError: (e) => setMsg(e?.message ? mapMarketError(e).kind === 'unknown' ? e.message : mapMarketError(e).message : 'Location was not shared.') });
    setOn(true);
  };
  const end = () => { if (stop.current) stop.current(); stop.current = null; setOn(false); marketService.stopSharing(order.order_id).then(load, (e) => setMsg(mapMarketError(e).message)); };
  return (
    <div className="mt-2" data-ordermap>
      {!validPoint(d.delivery_pin) && <p className="text-[12px] text-[#6B4F0B] bg-[#FBF3D5] rounded-lg px-2 py-1 mb-2">The shopper has not marked their place on the map. Use the address above, or call them.</p>}
      {!validPoint(d.shop_pin) && <p className="text-[12px] text-[#6B4F0B] bg-[#FBF3D5] rounded-lg px-2 py-1 mb-2">Your shop place has no map pin yet. Add it in My Business Profile, My places.</p>}
      {d.straight_km != null && <p className="text-[12px] text-[#5E6350] mb-1">{formatKm(d.straight_km)} in a straight line · about {formatKm(d.road_km_estimate)} by road (estimate)</p>}
      {markers.length > 0 && <GeoMap label="Order map" markers={markers} fit height={200} fallback={<p className="text-[12px] text-[#8B8766]">The map could not load. Use the address and phone above.</p>} />}
      {c?.lat != null && <p className="text-[12px] text-[#5E6350]" role="status">{d.fulfilment === 'TRANSPORTER' ? 'Transporter' : 'Your vehicle'} last seen {ageText(c.updated_at)}{c.km_to_drop != null ? ` · ${formatKm(c.km_to_drop)} from the shopper` : ''}.</p>}
      {c?.stale && <p className="text-[12px] text-[#6B4F0B]">The vehicle's last location is out of date.</p>}
      {c?.waiting && d.fulfilment === 'TRANSPORTER' && <p className="text-[12px] text-[#8B8766]">Waiting for the transporter to share their location.</p>}
      <div className="mt-2 flex flex-wrap gap-2">
        {validPoint(d.delivery_pin) && <a className={`${ghostBtn} !w-auto !px-3`} href={directionsUrl(d.delivery_pin)} target="_blank" rel="noreferrer"><Navigation size={14} /> Directions to the shopper</a>}
        {d.can_share_location && !on && <button type="button" className={`${primaryBtn} !w-auto !px-3`} onClick={begin}>Share my location</button>}
        {d.can_share_location && on && <button type="button" className={`${ghostBtn} !w-auto !px-3`} onClick={end}>Stop sharing</button>}
      </div>
      {on && <p className="mt-1 text-[11.5px] text-[#6F7461]" role="status">Sharing. Keep this page open and the screen on until you arrive.</p>}
      {msg && <p className="mt-1 text-[12px] text-[#9A3B2E]">{msg}</p>}
    </div>
  );
}
