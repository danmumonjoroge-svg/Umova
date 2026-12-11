// src/pos-erp/components/network/DisputePanel.jsx
//
// The problem raised on an order: the reason, the messages between the two businesses, and (buyer only) closing it.
// Shows nothing for an order that never had a problem. The database decides who may write and close.
import React, { useState } from 'react';
import { Loader2 } from 'lucide-react';
import { fieldClass } from '../workspace/Sheet';
import { Notice, Pill } from '../CardKit';
import { Field, dangerBtn, ghostBtn, primaryBtn, useIdempotentRef, useLoad } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { mapNetworkError } from '../../utils/networkHelpers';

export default function DisputePanel({ order, side, canWrite, online, onChanged }) {
  const d = useLoad(() => networkService.orderDispute(order.order_id), [order.order_id, order.status]);
  const [msg, setMsg] = useState('');
  const [closing, setClosing] = useState(false);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const sayRef = useIdempotentRef('NETSAY');
  const resRef = useIdempotentRef('NETRES');
  const v = d.data;
  if (!v || v.state === 'NONE' || v.ok !== true) return null;
  const open = v.state === 'OPEN';

  const run = async (fn) => { setBusy(true); setErr(null); try { await fn(); } catch (e) { setErr(mapNetworkError(e)); } finally { setBusy(false); } };
  const say = singleFlight(`net-say-${order.order_id}`, () => (msg.trim()
    ? run(async () => { await networkService.disputeSay(order.order_id, sayRef(msg.trim()), msg.trim()); setMsg(''); await d.reload(); })
    : setErr({ message: 'Write a short message first.' })));
  const resolve = singleFlight(`net-resolve-${order.order_id}`, () => (note.trim()
    ? run(async () => { await networkService.disputeResolve(order.order_id, resRef(note.trim()), note.trim()); setClosing(false); setNote(''); await d.reload(); onChanged?.(); })
    : setErr({ message: 'Say briefly how it was settled.' })));

  return (
    <div className="mb-3 rounded-xl border border-[#F0C2BB] bg-[#FFF8F6] p-2.5" data-testid="dispute-panel">
      <div className="flex items-center justify-between gap-2">
        <p className="text-[13px] font-bold text-[#A3352A]">A problem was raised</p>
        <Pill tone={open ? 'bad' : 'good'}>{open ? 'Open' : 'Closed'}</Pill>
      </div>
      {v.reason && <p className="text-[13px] text-[#23382B] mt-1 break-words">{v.raised_by_me ? 'You said' : `${side === 'SUPPLIER' ? 'The buyer' : 'The supplier'} said`}: {v.reason}</p>}
      {(v.messages || []).map((m, i) => (
        <div key={i} className={`mt-1.5 rounded-lg px-2 py-1.5 text-[12.5px] break-words ${m.kind === 'RESOLUTION' ? 'bg-[#E9F3EC] text-[#1F6B45]' : m.by_me ? 'bg-white border border-[#E3DBB8]' : 'bg-[#FBF7E4]'}`}>
          <b>{m.kind === 'RESOLUTION' ? 'Settled' : m.by_me ? 'You' : m.side === 'BUYER' ? 'Buyer' : 'Supplier'}</b>: {m.message}
        </div>
      ))}
      {err && <div className="mt-2"><Notice tone={err.kind === 'offline' ? 'gold' : 'bad'}>{err.message}</Notice></div>}
      {open && canWrite && (
        <div className="mt-2">
          <Field label="Add a message"><input className={fieldClass} value={msg} maxLength={500} onChange={(e) => setMsg(e.target.value)} /></Field>
          <button type="button" className={ghostBtn} disabled={busy || !online} onClick={say}>{busy && !closing ? <Loader2 size={14} className="animate-spin" /> : null} Send message</button>
          {side === 'BUYER' && !closing && <button type="button" className={`${primaryBtn} mt-2`} disabled={!online} onClick={() => setClosing(true)}>The problem is settled</button>}
          {side === 'BUYER' && closing && (
            <div className="mt-2">
              <Field label="How was it settled?"><input className={fieldClass} value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} /></Field>
              <button type="button" className={primaryBtn} disabled={busy || !online} onClick={resolve}>{busy ? <Loader2 size={14} className="animate-spin" /> : null} Close the problem</button>
              <button type="button" className={`${dangerBtn} mt-2`} onClick={() => setClosing(false)}>Not yet</button>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
