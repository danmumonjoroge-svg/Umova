import { t } from '../lib/i18n.js';
import React, { useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { api } from '../api/index.js';
import { useAsync } from '../lib/useAsync.js';
import { kes } from '../lib/format.js';
import { VEHICLES } from '../components/TransporterPicker.jsx';

const LABEL = { PLACED: 'Waiting for the shop', ACCEPTED: 'Accepted', REJECTED: 'Declined', PREPARING: 'Being prepared', READY: 'Ready', DISPATCHED: 'On the way', COLLECTED: 'Collected', COMPLETED: 'Completed', CANCELLED: 'Cancelled' };
const CHANNEL = { COLLECTION: 'Collection', SELLER_DELIVERY: 'Delivery by the shop', TRANSPORTER: 'Your own transporter' };

function Review({ o, done }) {
  const [r, setR] = useState(5), [c, setC] = useState(''), [msg, setMsg] = useState('');
  return (<div className="review"><label>{t('Rating')} <select value={r} onChange={(e) => setR(+e.target.value)}>{[5, 4, 3, 2, 1].map((n) => <option key={n}>{n}</option>)}</select></label>
    <input placeholder={t('Comment (optional)')} aria-label={t('Review comment')} value={c} onChange={(e) => setC(e.target.value)} />
    <button className="btn green" onClick={() => api.review(o.order_id, { overall: r }, c).then(done, (e) => setMsg(e.message))}>{t('Submit review')}</button>{msg && <p className="warn small">{msg}</p>}</div>);
}
function Transport({ o, reload }) {
  const x = o.transporter; const [msg, setMsg] = useState(''), [kind, setKind] = useState('LATE'), [note, setNote] = useState(''), [open, setOpen] = useState(false), [stars, setStars] = useState(5);
  const sent = () => { setMsg(t('Thank you. We will follow this up with the transporter.')); setOpen(false); };
  return (
    <div className="tbox">
      <p className="small"><b>{t('Transporter')}:</b> {x.name} · {t(VEHICLES[x.vehicle_type] || x.vehicle_type)} · <span className="reg">{x.vehicle_reg}</span> · <a href={`tel:${x.phone}`}>{x.phone}</a></p>
      {x.responsible_for_goods && <p className="small muted">{t('The goods have left the shop: the transporter is responsible for them until you receive them.')}</p>}
      {['COLLECTED', 'COMPLETED'].includes(o.status) && <button className="link small" onClick={() => setOpen(!open)}>{t('Report a problem with the delivery')}</button>}
      {open && <div className="review"><label>{t('Problem')} <select value={kind} onChange={(e) => setKind(e.target.value)}><option value="LATE">{t('Late')}</option><option value="DAMAGED">{t('Damaged')}</option><option value="LOST">{t('Lost')}</option></select></label>
        <input placeholder={t('What happened?')} aria-label={t('What happened?')} value={note} onChange={(e) => setNote(e.target.value)} />
        <button className="btn ghost" onClick={() => api.reportDeliveryProblem(o.order_id, kind, note).then(sent, (e) => setMsg(e.message))}>{t('Send report')}</button></div>}
      {o.status === 'COMPLETED' && !x.rated && <div className="review"><label>{t('Rate the transporter')} <select value={stars} onChange={(e) => setStars(+e.target.value)}>{[5, 4, 3, 2, 1].map((n) => <option key={n}>{n}</option>)}</select></label>
        <button className="btn green" onClick={() => api.rateTransporter(o.order_id, stars).then(reload, (e) => setMsg(e.message))}>{t('Submit rating')}</button></div>}
      {msg && <p className="small">{msg}</p>}
    </div>
  );
}
export default function Orders() {
  const [sp] = useSearchParams();
  const [tick, setTick] = useState(0);
  const { data, error } = useAsync(() => api.myOrders(), [tick]);
  const [rev, setRev] = useState(null);
  const act = (id, a) => api.orderAction(id, a).then(() => setTick(tick + 1), (e) => alert(e.message));
  return (
    <main className="page">
      <h1>{t('My Orders')}</h1>
      {sp.get('placed') && <p className="ok" role="status">{t('Order {ref} placed. Each shop will confirm its part.', { ref: sp.get('placed') })}</p>}
      {error && <p className="warn">{t('Sign in to see your orders.')}</p>}
      {data && (data.items || []).length === 0 && <p className="muted">{t('No orders yet.')}</p>}
      {(data?.items || []).map((c) => (
        <section className="card" key={c.checkout_ref}><h2>{c.checkout_ref}</h2>
          {c.orders.map((o) => (
            <div className="suborder" key={o.order_id}>
              <p className="row"><b>{o.seller_name}</b><span className="status">{t(LABEL[o.status] || o.status)}</span></p>
              <ul className="plainlist">{o.lines.map((l) => <li key={l.listing_id} className="row small"><span>{l.title} × {l.qty}</span><span>{kes(l.line_total)}</span></li>)}</ul>
              <p className="muted small">{t(CHANNEL[o.fulfilment] || o.fulfilment)} · {t('Goods')} {kes(o.goods_total)}{o.delivery_fee > 0 ? ` + ${t('delivery')} ${kes(o.delivery_fee)}` : ''}{o.fulfilment !== 'COLLECTION' && o.delivery_fee == null ? ` · ${t('transport price agreed directly')}` : ''}</p>
              {o.collection_info?.note && <p className="small">{t('Pickup')}: {o.collection_info.note}</p>}
              {o.transporter && <Transport o={o} reload={() => setTick((n) => n + 1)} />}
              {o.seller_note && <p className="small">{t('Shop note')}: {o.seller_note}</p>}
              <div className="row gap">
                {['PLACED', 'ACCEPTED'].includes(o.status) && <button className="btn ghost" onClick={() => act(o.order_id, 'CANCEL')}>{t('Cancel order')}</button>}
                {['DISPATCHED', 'COLLECTED'].includes(o.status) && <button className="btn green" onClick={() => act(o.order_id, 'RECEIVED')}>{t('I received it')}</button>}
                {o.status === 'COMPLETED' && !o.reviewed && <button className="btn ghost" onClick={() => setRev(o.order_id)}>{t('Review shop')}</button>}
              </div>
              {rev === o.order_id && <Review o={o} done={() => { setRev(null); setTick(tick + 1); }} />}
            </div>))}
        </section>))}
    </main>
  );
}
