// src/pos-erp/components/network/ShipmentPanel.jsx
//
// The trips of one order and how its delivery was priced, inside the order sheet. Both sides read; only the supplier records a trip
// and moves it forward. The database decides who may and which steps are allowed; hiding a button here is only politeness.
// The driver's name and phone are the buyer's to see (for this order only). Nothing here shows rates, places or the supplier's costs to a buyer.
import React, { useEffect, useState } from 'react';
import { Loader2, Phone, Truck } from 'lucide-react';
import { fieldClass } from '../workspace/Sheet';
import { Notice, Pill } from '../CardKit';
import { Field, KeyValues, ghostBtn, primaryBtn, useIdempotentRef, useLoad } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { mapNetworkError, money, nextShipmentSteps, parseDriverPhone, shipmentLabel } from '../../utils/networkHelpers';

const day = (d) => (d ? new Date(`${String(d).slice(0, 10)}T00:00:00`).toLocaleDateString(undefined, { day: 'numeric', month: 'short' }) : null);

// how delivery was priced (only orders placed with a delivery quote have this)
function PricingView({ orderId, side }) {
  const [v, setV] = useState(null);
  useEffect(() => {
    let live = true;
    networkService.orderDelivery(orderId).then((r) => { if (live) setV(r); }).catch(() => {});
    return () => { live = false; };
  }, [orderId]);
  if (!v?.ok) return null;
  const free = v.delivery_free_reason === 'SUPPLIER_PAYS';
  const rows = side === 'BUYER'
    ? [{ label: 'Delivery', value: free ? 'Free' : money(v.delivery_charged) }, v.vehicle?.name ? { label: 'Vehicle', value: `${v.vehicle.count > 1 ? `${v.vehicle.count} x ` : ''}${v.vehicle.name}` } : null,
       v.distance?.km != null ? { label: 'Distance', value: `${v.distance.km} km` } : null]
    : [{ label: 'Delivery charged to the buyer', value: Number(v.delivery_charged) > 0 ? money(v.delivery_charged) : 'Free' },
       Number(v.delivery_borne_by_supplier) > 0 ? { label: 'Delivery you pay', value: money(v.delivery_borne_by_supplier) } : null,
       v.vehicle?.name ? { label: 'Vehicle needed', value: `${v.vehicle.count > 1 ? `${v.vehicle.count} x ` : ''}${v.vehicle.name}` } : null,
       v.load?.kg != null ? { label: 'Load', value: `${v.load.kg} kg` } : null, v.distance?.km != null ? { label: 'Distance', value: `${v.distance.km} km` } : null,
       v.dest_town || v.dest_county ? { label: 'Area', value: [v.dest_town, v.dest_county].filter(Boolean).join(', ') } : null];
  return (
    <div className="mb-3">
      <p className="text-[12px] font-bold text-[#23382B] mb-1">How delivery was priced</p>
      <KeyValues rows={rows} />
    </div>
  );
}

function AddTrip({ orderId, online, onDone }) {
  const [f, setF] = useState({ vehicle: '', driverName: '', driverPhone: '', expectedDate: '', note: '' });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const ref = useIdempotentRef('NETSHP');
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }));
  const save = singleFlight(`net-ship-${orderId}`, async () => {
    setErr(null);
    if (f.vehicle.trim().length < 2) return setErr({ message: 'Enter the vehicle, for example its registration number.' });
    const ph = parseDriverPhone(f.driverPhone); if (ph.error) return setErr({ message: ph.error });
    setBusy(true);
    try {
      await networkService.addShipment({ orderId, clientRef: ref(JSON.stringify(f)), vehicle: f.vehicle.trim(), driverName: f.driverName.trim(), driverPhone: ph.value, expectedDate: f.expectedDate, note: f.note.trim() });
      onDone();
    } catch (e) { setErr(mapNetworkError(e)); } finally { setBusy(false); }
  });
  return (
    <div className="rounded-xl border border-[#E3DBB8] p-2.5 mb-3">
      <p className="text-[13px] font-bold text-[#23382B] mb-2">Add a delivery trip</p>
      {err && <Notice tone={err.kind === 'offline' ? 'gold' : 'bad'}>{err.message}</Notice>}
      <Field label="Vehicle (for example the registration number)"><input className={fieldClass} value={f.vehicle} onChange={set('vehicle')} /></Field>
      <Field label="Driver name (optional)"><input className={fieldClass} value={f.driverName} onChange={set('driverName')} /></Field>
      <Field label="Driver phone (optional)" hint="The buyer sees this for this order only."><input inputMode="tel" className={fieldClass} value={f.driverPhone} onChange={set('driverPhone')} /></Field>
      <Field label="Expected delivery date (optional)"><input type="date" className={fieldClass} value={f.expectedDate} onChange={set('expectedDate')} /></Field>
      <Field label="Note for the buyer (optional)"><input className={fieldClass} value={f.note} onChange={set('note')} /></Field>
      <button type="button" className={primaryBtn} disabled={busy || !online} onClick={save}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Truck size={16} />} Save trip</button>
    </div>
  );
}

export default function ShipmentPanel({ order, side, canAct, online }) {
  const trips = useLoad(() => networkService.orderShipments(order.order_id), [order.order_id, order.status]);
  const [busyId, setBusyId] = useState(null);
  const [err, setErr] = useState(null);
  const list = Array.isArray(trips.data) ? trips.data : [];
  const delivery = order.delivery_method === 'DELIVERY';
  const sent = ['DISPATCHED', 'PARTIALLY_RECEIVED', 'RECEIVED', 'DISPUTED'].includes(order.status);
  const step = (id, status) => singleFlight(`net-trip-${id}-${status}`, async () => {
    setErr(null); setBusyId(id);
    try { await networkService.updateShipment(id, status); await trips.reload(); } catch (e) { setErr(mapNetworkError(e)); } finally { setBusyId(null); }
  })();

  return (
    <div>
      <PricingView orderId={order.order_id} side={side} />
      {delivery && sent && (
        <div className="mb-3">
          <p className="text-[12px] font-bold text-[#23382B] mb-1">Delivery trips</p>
          {err && <Notice tone={err.kind === 'offline' ? 'gold' : 'bad'}>{err.message}</Notice>}
          {list.length === 0 && <p className="text-[12px] text-[#8B8766] mb-2">{side === 'BUYER' ? 'The supplier has not added trip details yet.' : 'No trip recorded yet.'}</p>}
          {list.map((t) => (
            <div key={t.shipment_id} className="rounded-xl border border-[#E3DBB8] bg-white p-2.5 mb-2">
              <div className="flex items-center justify-between gap-2">
                <p className="text-[13px] font-bold text-[#23382B] min-w-0 truncate">Trip {t.shipment_no}: {t.vehicle}</p>
                <Pill tone={t.status === 'OUT_FOR_DELIVERY' ? 'good' : 'gold'}>{shipmentLabel(t.status, side)}</Pill>
              </div>
              {(t.driver_name || t.expected_date) && <p className="text-[12px] text-[#4B5646] mt-1">{[t.driver_name && `Driver ${t.driver_name}`, t.expected_date && `Expected ${day(t.expected_date)}`].filter(Boolean).join(' · ')}</p>}
              {t.note && <p className="text-[12px] text-[#6F7461] mt-0.5 break-words">{t.note}</p>}
              {t.driver_phone && side === 'BUYER' && <a href={`tel:${t.driver_phone.replace(/ /g, '')}`} className={`${ghostBtn} mt-2`}><Phone size={15} /> Call the driver</a>}
              {canAct && nextShipmentSteps(t.status).length > 0 && ['DISPATCHED', 'PARTIALLY_RECEIVED'].includes(order.status) && (
                <div className="mt-2 flex gap-2">
                  {nextShipmentSteps(t.status).map(([s, label]) => (
                    <button key={s} type="button" className={`${ghostBtn} flex-1`} disabled={!online || busyId === t.shipment_id} onClick={() => step(t.shipment_id, s)}>{busyId === t.shipment_id ? <Loader2 size={14} className="animate-spin" /> : null} {label}</button>
                  ))}
                </div>
              )}
            </div>
          ))}
          {canAct && order.status === 'DISPATCHED' && list.length < 10 && <AddTrip orderId={order.order_id} online={online} onDone={trips.reload} />}
        </div>
      )}
    </div>
  );
}
