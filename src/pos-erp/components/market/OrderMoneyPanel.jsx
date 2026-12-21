// src/pos-erp/components/market/OrderMoneyPanel.jsx
// The money side of one Market order, in plain words: what was paid, whether it is now a sale, returns, and money to send back.
// Cash is recorded as a sale when the order is completed; M-Pesa (or card/bank) as soon as the payment is recorded here or matched to a received payment.
// This screen never sends money: a refund is a reminder until the shop says it has been sent.
import React, { useCallback, useEffect, useState } from 'react';
import { marketService } from '../../services/marketService';
import { mapMarketError, money } from '../../utils/marketHelpers';
import { ghostBtn, primaryBtn, dangerBtn } from '../network/networkKit';

const METHODS = [['MOBILE_MONEY', 'M-Pesa'], ['CASH', 'Cash'], ['CARD', 'Card'], ['BANK', 'Bank'], ['OTHER', 'Other']];
const POSTING_TEXT = {
  NOT_POSTED: 'Not a sale yet. Cash orders become a sale when the shopper receives them; M-Pesa orders as soon as the payment is recorded.',
  POSTED: 'Recorded as a sale',
  REVERSED: 'Sale cancelled and stock put back',
  FAILED: 'The sale could not be recorded yet',
};
const inputCls = 'w-full border border-[#E3DBB8] rounded-xl px-3 min-h-[44px] text-sm bg-white';
const warnText = (w) => String(w).replace(/^[A-Z_]+:\s*/, '');

export default function OrderMoneyPanel({ order, canPay, canReturn, onChanged }) {
  const [d, setD] = useState(null), [err, setErr] = useState(''), [busy, setBusy] = useState(false), [msg, setMsg] = useState('');
  const [method, setMethod] = useState('MOBILE_MONEY'), [amount, setAmount] = useState(''), [ref, setRef] = useState('');
  const [sugg, setSugg] = useState([]);
  const [returning, setReturning] = useState(false), [qty, setQty] = useState({}), [reason, setReason] = useState('');
  const [refCode, setRefCode] = useState({});
  const load = useCallback(() => marketService.orderMoney(order.order_id).then((r) => { setD(r); setErr(''); }, (e) => setErr(mapMarketError(e).message)), [order.order_id, order.status]);
  useEffect(() => { load(); }, [load]);
  const owed = d ? Math.max(0, Number(d.due) - Number(d.paid)) : 0;
  const posted = d && ['POSTED', 'REVERSED'].includes(d.posting);
  useEffect(() => { if (d && owed > 0 && canPay && !posted) marketService.suggestReceived(order.order_id).then((r) => setSugg(r.items || []), () => setSugg([])); else setSugg([]); }, [d?.paid, d?.posting]);   // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { if (d && owed > 0) setAmount(String(owed)); }, [d?.paid]);   // eslint-disable-line react-hooks/exhaustive-deps

  const run = async (fn, done) => {
    if (busy) return; setBusy(true); setErr(''); setMsg('');
    try { const r = await fn(); setMsg(done(r)); await load(); if (onChanged) onChanged(); return r; }
    catch (e) { setErr(mapMarketError(e).message); } finally { setBusy(false); }
  };
  const record = () => run(() => marketService.recordPayment(order.order_id, method, Number(amount), ref),
    (r) => (r.posting === 'POSTED' ? 'Payment saved. This order is now recorded as a sale.' : `Payment saved. KES ${money(Number(r.due) - Number(r.paid)).replace(/^KES\s*/, '')} still to come.`));
  const match = (s) => run(() => marketService.matchReceived(order.order_id, s.c2b_id), (r) => (r.posting === 'POSTED' ? 'Matched. This order is now recorded as a sale.' : 'Matched. The rest is still to come.'));
  const sendReturn = () => {
    const lines = (d.lines || []).map((l) => ({ order_line_id: l.order_line_id, qty: Number(qty[l.order_line_id] || 0) })).filter((l) => l.qty > 0);
    return run(() => marketService.returnItems(order.order_id, lines, reason), (r) => { setReturning(false); setQty({}); setReason(''); return `Return saved. You owe the shopper ${money(r.refund_due)} (${r.method === 'CASH' ? 'cash' : r.method === 'MOBILE_MONEY' ? 'M-Pesa' : r.method.toLowerCase()}). It stays on your list until you confirm it was sent.`; });
  };
  if (err && !d) return <p className="mt-2 text-[12px] text-[#9A3B2E]">{err}</p>;
  if (!d) return <p className="mt-2 text-[12px] text-[#8B8766]">Loading the money details…</p>;
  const canTake = canPay && !posted && !['CANCELLED', 'REJECTED'].includes(order.status) && owed > 0;
  const returnable = (d.lines || []).some((l) => Number(l.sold) - Number(l.returned) > 0);
  const dueRefunds = (d.refunds || []).filter((r) => r.status === 'DUE');
  return (
    <div className="mt-2 rounded-xl border border-[#E3DBB8] bg-[#FFFDF4] px-3 py-2 text-[12.5px]" data-money>
      <p className="font-bold text-[#23382B]">Money for this order</p>
      <p>Goods {money(d.due)} · received {money(d.paid)}{owed > 0 && !posted ? ` · still to come ${money(owed)}` : ''}</p>
      <p className={d.posting === 'FAILED' ? 'text-[#9A3B2E] font-semibold' : 'text-[#5E6350]'} data-posting={d.posting}>{POSTING_TEXT[d.posting] || d.posting}{d.sale_number ? ` · ${d.sale_number}` : ''}</p>
      {d.posting === 'FAILED' && <p className="text-[#9A3B2E]">{d.error}{canPay && <> <button type="button" className="underline font-semibold" disabled={busy} onClick={() => run(() => marketService.retryPosting(order.order_id), (r) => (r.ok ? 'Recorded as a sale.' : 'Still could not record it.'))}>Try again</button></>}</p>}
      {(d.warnings || []).map((w) => <p key={w} className="mt-1 text-[11.5px] text-[#6B4F0B] bg-[#FBF3D5] rounded-lg px-2 py-1">{warnText(w)}</p>)}
      {(d.payments || []).length > 0 && <ul className="mt-1" data-payments>{d.payments.map((p, i) => <li key={i}>{METHODS.find((m) => m[0] === p.method)?.[1] || p.method} {money(p.amount)}{p.reference ? ` · ${p.reference}` : ''}</li>)}</ul>}
      {dueRefunds.map((r) => (
        <div key={r.id} className="mt-2 rounded-lg border border-[#E7C9A0] bg-[#FFF6E8] px-2 py-2" data-refund-due>
          <p className="font-semibold text-[#6B4F0B]">Send back {money(r.amount)} by {r.method === 'CASH' ? 'cash' : r.method === 'MOBILE_MONEY' ? 'M-Pesa' : r.method.toLowerCase()}</p>
          {canReturn && <div className="mt-1 flex gap-2">
            {r.method !== 'CASH' && <input aria-label="Code of the money you sent back" placeholder="M-Pesa code you sent" className={inputCls} value={refCode[r.id] || ''} onChange={(e) => setRefCode({ ...refCode, [r.id]: e.target.value })} />}
            <button type="button" className={primaryBtn} disabled={busy} onClick={() => run(() => marketService.confirmRefund(r.id, refCode[r.id]), () => 'Marked as sent.')}>I have sent it</button></div>}
        </div>))}
      {canTake && (
        <div className="mt-2 space-y-2" data-record-payment>
          <p className="font-semibold text-[#23382B]">Record a payment</p>
          {sugg.length > 0 && <div data-suggest><p className="text-[11.5px] text-[#5E6350]">Received payments that look like this order:</p>
            {sugg.map((s) => <div key={s.c2b_id} className="flex items-center justify-between gap-2 mt-1"><span className="min-w-0 truncate">{s.trans_id} · {money(s.amount)}{s.payer ? ` · ${s.payer}` : ''}</span><button type="button" className={ghostBtn} disabled={busy} onClick={() => match(s)}>Use this</button></div>)}</div>}
          <div className="grid grid-cols-2 gap-2">
            <select aria-label="How it was paid" className={inputCls} value={method} onChange={(e) => setMethod(e.target.value)}>{METHODS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
            <input aria-label="Amount received" inputMode="decimal" className={inputCls} value={amount} onChange={(e) => setAmount(e.target.value.replace(/[^0-9.]/g, ''))} />
          </div>
          {method !== 'CASH' && <input aria-label={method === 'MOBILE_MONEY' ? 'M-Pesa code' : 'Payment reference'} placeholder={method === 'MOBILE_MONEY' ? 'M-Pesa code from the message' : 'Reference'} className={inputCls} value={ref} onChange={(e) => setRef(e.target.value)} />}
          <button type="button" className={primaryBtn} disabled={busy || !Number(amount) || (method !== 'CASH' && ref.trim().length < 3)} onClick={record}>Save payment</button>
          <p className="text-[11px] text-[#8B8766]">Cash received at the door is recorded automatically when the shopper confirms they received the order.</p>
        </div>)}
      {canReturn && d.posting === 'POSTED' && returnable && !returning && <button type="button" className={`${ghostBtn} mt-2`} onClick={() => setReturning(true)}>Return items</button>}
      {returning && (
        <div className="mt-2 space-y-2" data-return>
          <p className="font-semibold text-[#23382B]">What is coming back?</p>
          {(d.lines || []).map((l) => { const left = Number(l.sold) - Number(l.returned); return left > 0 && (
            <label key={l.order_line_id} className="flex items-center justify-between gap-2"><span className="min-w-0 truncate">{l.title} (up to {left})</span>
              <input aria-label={`Return quantity for ${l.title}`} inputMode="decimal" className="w-20 border border-[#E3DBB8] rounded-lg px-2 min-h-[40px] text-sm" value={qty[l.order_line_id] || ''} onChange={(e) => setQty({ ...qty, [l.order_line_id]: e.target.value.replace(/[^0-9.]/g, '') })} /></label>); })}
          <input aria-label="Reason for the return" placeholder="Reason (at least 5 letters)" className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} maxLength={300} />
          <div className="flex gap-2">
            <button type="button" className={dangerBtn} disabled={busy || reason.trim().length < 5 || !Object.values(qty).some((v) => Number(v) > 0)} onClick={sendReturn}>Confirm return</button>
            <button type="button" className={ghostBtn} onClick={() => setReturning(false)}>Back</button></div>
        </div>)}
      {msg && <p className="mt-1 text-[#1F6B45] font-semibold" role="status">{msg}</p>}
      {err && <p className="mt-1 text-[#9A3B2E]" role="alert">{err}</p>}
    </div>
  );
}
