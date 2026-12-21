// src/pos-erp/pages/MarketOrdersPage.jsx
// Umova Market orders for this shop: answer new orders, prepare, hand over. One card per shopper order.
// Shows the shopper's name, phone and address (needed to serve them) and, when the shopper chose their own transporter,
// that transporter's name, vehicle number and phone, so the goods are handed to the right person.
import React, { useState } from 'react';
import { Phone, Truck } from 'lucide-react';
import { FitPage, FilterChips, Pill, LoadingBlock, EmptyBlock, Notice } from '../components/CardKit';
import { OfflineBanner, useLoad, useOnline, primaryBtn, ghostBtn, dangerBtn } from '../components/network/networkKit';
import { marketService } from '../services/marketService';
import OrderMapPanel from '../components/market/OrderMapPanel';
import OrderMoneyPanel from '../components/market/OrderMoneyPanel';
import { usePermissions } from '../navigation/PermissionsContext';
import { FILTERS, channelLabel, handoverHint, mapMarketError, money, needsReason, orderLabel, orderTone, sellerActions, VEHICLE_LABEL } from '../utils/marketHelpers';

function OrderCard({ o, canAct, canPay, canReturn, busy, onAct, onChanged }) {
  const [declining, setDeclining] = useState(false);
  const [reason, setReason] = useState('');
  const [mapOpen, setMapOpen] = useState(false);
  const [moneyOpen, setMoneyOpen] = useState(false);
  const acts = canAct ? sellerActions(o) : [];
  const hint = handoverHint(o);
  const cls = { primary: primaryBtn, ghost: ghostBtn, danger: dangerBtn };
  return (
    <article className="bg-white border border-[#E3DBB8] rounded-2xl p-3" data-order={o.order_ref}>
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0"><p className="text-[13px] font-bold text-[#23382B] truncate">{o.buyer_name}</p><p className="text-[11px] text-[#8B8766]">{o.order_ref}</p></div>
        <Pill tone={orderTone(o.status)}>{orderLabel(o.status)}</Pill>
      </div>
      <ul className="mt-2 space-y-1">{(o.lines || []).map((l) => (
        <li key={l.listing_id} className="flex justify-between gap-2 text-[12.5px]"><span className="min-w-0 truncate">{l.title} × {Number(l.qty)}</span><span className="shrink-0">{money(l.line_total)}</span></li>))}</ul>
      <p className="mt-1 flex justify-between text-[13px] font-bold text-[#23382B]"><span>Goods</span><span>{money(o.goods_total)}</span></p>
      <p className="mt-1 text-[12px] text-[#5E6350]">{channelLabel(o.fulfilment)}{o.fulfilment === 'SELLER_DELIVERY' && (o.delivery_fee == null ? ' · fee agreed with the shopper' : o.delivery_fee > 0 ? ` · delivery ${money(o.delivery_fee)}` : ' · free delivery')}
        {o.fulfilment === 'TRANSPORTER' && ' · the shopper agrees the transport price with the transporter'}</p>
      {o.delivery_address && <p className="text-[12px] text-[#5E6350]">To: {o.delivery_address}</p>}
      {o.buyer_note && <p className="text-[12px] italic text-[#5E6350]">“{o.buyer_note}”</p>}
      <a href={`tel:${o.buyer_phone}`} className="mt-1 inline-flex items-center gap-1 text-[12px] font-semibold text-[#1F6B45]"><Phone size={12} /> {o.buyer_phone}</a>
      {o.transporter && (
        <div className="mt-2 rounded-xl border border-[#E3DBB8] bg-[#FFFDF4] px-3 py-2 text-[12.5px]" data-transporter>
          <p className="font-bold text-[#23382B] flex items-center gap-1"><Truck size={13} /> {o.transporter.name}</p>
          <p>{VEHICLE_LABEL[o.transporter.vehicle_type] || o.transporter.vehicle_type} · <span className="font-mono font-bold">{o.transporter.vehicle_reg}</span></p>
          <a href={`tel:${o.transporter.phone}`} className="text-[#1F6B45] font-semibold">{o.transporter.phone}</a>
          {o.transporter.responsible_for_goods && <p className="mt-1 text-[11.5px] text-[#6F7461]">Handed over. The transporter is responsible for the goods.</p>}
        </div>)}
      {o.fulfilment !== 'COLLECTION' && ['PLACED', 'ACCEPTED', 'PREPARING', 'READY', 'DISPATCHED', 'COLLECTED'].includes(o.status) && (
        <button type="button" className="mt-2 text-[12px] font-semibold text-[#1F6B45] underline" aria-expanded={mapOpen} onClick={() => setMapOpen((v) => !v)}>{mapOpen ? 'Hide map' : 'Show on map'}</button>)}
      {mapOpen && <OrderMapPanel order={o} />}
      <button type="button" className="mt-2 ml-3 text-[12px] font-semibold text-[#1F6B45] underline" aria-expanded={moneyOpen} onClick={() => setMoneyOpen((v) => !v)}>{moneyOpen ? 'Hide money' : 'Money & returns'}</button>
      {moneyOpen && <OrderMoneyPanel order={o} canPay={canPay} canReturn={canReturn} onChanged={onChanged} />}
      {hint && o.status === 'READY' && <p className="mt-2 text-[11.5px] text-[#6B4F0B] bg-[#FBF3D5] rounded-lg px-2 py-1">{hint}</p>}
      {o.seller_note && <p className="mt-1 text-[12px] text-[#5E6350]">Your note: {o.seller_note}</p>}
      {acts.length > 0 && !declining && (
        <div className="mt-3 flex gap-2">{acts.map(([action, label, kind]) => (
          <button key={action} type="button" disabled={busy} className={cls[kind]} onClick={() => (needsReason(action) ? setDeclining(true) : onAct(o, action))}>{label}</button>))}</div>)}
      {declining && (
        <div className="mt-3 space-y-2">
          <input aria-label="Reason for declining" placeholder="Short reason for the shopper (required)" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={300}
            className="w-full border border-[#E3DBB8] rounded-xl px-3 min-h-[44px] text-sm" />
          <div className="flex gap-2">
            <button type="button" className={dangerBtn} disabled={busy || reason.trim().length < 3} onClick={() => onAct(o, 'REJECT', reason.trim())}>Confirm decline</button>
            <button type="button" className={ghostBtn} onClick={() => setDeclining(false)}>Back</button>
          </div>
        </div>)}
    </article>
  );
}

export default function MarketOrdersPage() {
  const online = useOnline();
  const { can } = usePermissions();
  const canAct = can('sales.create');
  const canPay = can('payments.record');
  const canReturn = can('refunds.approve');
  const todo = useLoad(() => marketService.moneyTodo().catch(() => null), []);
  const list = useLoad(() => marketService.orders(), []);
  const [filter, setFilter] = useState('NEW');
  const [busyId, setBusyId] = useState(null);
  const [err, setErr] = useState(null);
  const rows = list.data?.items || [];
  const f = FILTERS.find((x) => x.key === filter);
  const shown = rows.filter(f.test);
  const act = async (o, action, note) => {
    if (busyId) return;
    setBusyId(o.order_id); setErr(null);
    try { await marketService.orderAction(o.order_id, action, note); await list.reload(); }
    catch (e) { setErr(mapMarketError(e).message); await list.reload(); } finally { setBusyId(null); }
  };
  return (
    <FitPage title="Market Orders" subtitle="Orders from shoppers on Umova Market."
      toolbar={<FilterChips options={FILTERS.map((x) => ({ key: x.key, label: x.label, count: rows.filter(x.test).length }))} value={filter} onChange={setFilter} />}>
      {!online && <OfflineBanner />}
      {err && <Notice tone="bad">{err}</Notice>}
      {todo.data && ((todo.data.refunds_due || []).length > 0 || (todo.data.failed || []).length > 0) && (
        <Notice tone="gold"><span data-money-todo>
          {(todo.data.refunds_due || []).length > 0 && <>Money to send back to shoppers: {(todo.data.refunds_due || []).map((r) => `${r.order_ref} (${money(r.amount)})`).join(', ')}. </>}
          {(todo.data.failed || []).length > 0 && <>Not yet recorded as sales: {(todo.data.failed || []).map((r) => r.order_ref).join(', ')}. Open “Money &amp; returns” on those orders.</>}
        </span></Notice>)}
      {list.loading && !list.data ? <LoadingBlock />
        : list.error && !list.data ? <Notice>Could not load orders. <button type="button" className="underline font-semibold" onClick={list.reload}>Try again</button></Notice>
        : shown.length === 0 ? <EmptyBlock>{filter === 'NEW' ? 'No new orders waiting for you.' : 'Nothing here.'}</EmptyBlock>
        : <div className="grid gap-3 sm:grid-cols-2">{shown.map((o) => <OrderCard key={o.order_id} o={o} canAct={canAct} canPay={canPay} canReturn={canReturn} busy={busyId === o.order_id} onAct={act} onChanged={() => { list.reload(); todo.reload(); }} />)}</div>}
    </FitPage>
  );
}
