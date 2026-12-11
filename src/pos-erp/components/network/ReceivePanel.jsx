// src/pos-erp/components/network/ReceivePanel.jsx
//
// The buyer records what arrived. Quantities start at "everything still to receive"; the buyer lowers them when less came.
// A trip can be named, which marks that trip delivered. This records quantities only: it does not post stock or a purchase.
import React, { useState } from 'react';
import { Loader2 } from 'lucide-react';
import { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, primaryBtn, useIdempotentRef, useLoad } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { mapNetworkError, outstandingQty, qtyText, receiptLines } from '../../utils/networkHelpers';

export default function ReceivePanel({ order, online, onDone }) {
  const trips = useLoad(() => networkService.orderShipments(order.order_id), [order.order_id]);
  const [typed, setTyped] = useState({});
  const [shipmentId, setShipmentId] = useState('');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const ref = useIdempotentRef('NETRCV');
  const open = (order.lines || []).filter((l) => outstandingQty(l) > 0);
  const open_trips = (Array.isArray(trips.data) ? trips.data : []).filter((t) => t.status !== 'DELIVERED');

  const save = singleFlight(`net-receive-${order.order_id}`, async () => {
    setErr(null);
    const r = receiptLines(order.lines || [], typed);
    if (r.error) return setErr({ message: r.error });
    setBusy(true);
    try {
      await networkService.receiveOrder({ orderId: order.order_id, clientRef: ref(JSON.stringify([r.lines, shipmentId, note])), lines: r.lines, note: note.trim() || null, shipmentId: shipmentId || null });
      onDone();
    } catch (e) { setErr(mapNetworkError(e)); } finally { setBusy(false); }
  });

  return (
    <div>
      <p className="text-[13px] font-bold text-[#23382B] mb-2">What arrived?</p>
      {err && <Notice tone={err.kind === 'offline' ? 'gold' : 'bad'}>{err.message}</Notice>}
      {open.map((l) => (
        <Field key={l.line_id} label={`${l.product_name} (up to ${qtyText(outstandingQty(l))})`}>
          <input inputMode="decimal" className={fieldClass} value={typed[l.line_id] ?? String(outstandingQty(l))} onChange={(e) => setTyped((t) => ({ ...t, [l.line_id]: e.target.value.replace(/[^0-9.]/g, '') }))} />
        </Field>
      ))}
      {open_trips.length > 0 && (
        <Field label="Which trip brought it? (optional)" hint="That trip is then marked delivered.">
          <select className={fieldClass} value={shipmentId} onChange={(e) => setShipmentId(e.target.value)}>
            <option value="">Not sure / not listed</option>
            {open_trips.map((t) => <option key={t.shipment_id} value={t.shipment_id}>{`Trip ${t.shipment_no}: ${t.vehicle}`}</option>)}
          </select>
        </Field>
      )}
      <Field label="Note (optional)"><input className={fieldClass} value={note} onChange={(e) => setNote(e.target.value)} /></Field>
      <p className="text-[11px] text-[#8B8766] mb-2">This records what arrived. If something is missing or damaged, report a problem instead of receiving it.</p>
      <button type="button" className={primaryBtn} disabled={busy || !online} onClick={save}>{busy && <Loader2 size={16} className="animate-spin" />} Save what arrived</button>
    </div>
  );
}
