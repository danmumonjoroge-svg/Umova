import React, { useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { t } from '../lib/i18n.js';
import { api } from '../api/index.js';
import { useStore } from '../lib/store.jsx';
import { useAsync } from '../lib/useAsync.js';
import { kes, newRef } from '../lib/format.js';
import TransporterPicker from '../components/TransporterPicker.jsx';

const NEEDS_ADDRESS = ['SELLER_DELIVERY', 'TRANSPORTER'];
export default function Checkout() {
  const nav = useNavigate();
  const { basket, clear, place } = useStore();
  const ref = useRef(newRef()); // same reference on every retry: a double tap or a lost connection never makes two orders
  const ids = [...new Set(basket.map((l) => l.seller_id))];
  const { data: shops } = useAsync(() => Promise.all(ids.map((i) => api.seller(i, place))), [ids.join()]);
  const [fu, setFu] = useState({});
  const [name, setName] = useState(''), [phone, setPhone] = useState(''), [note, setNote] = useState('');
  const [busy, setBusy] = useState(false), [err, setErr] = useState(null), [shown, setShown] = useState(null);
  if (!basket.length) return <main className="page"><p className="muted">{t('Your basket is empty.')} <Link to="/search">{t('Find something')}</Link>.</p></main>;
  const goods = basket.reduce((a, l) => a + l.unit_price * l.qty, 0);
  const method = (s) => fu[s.id]?.method || (s.collection ? 'COLLECTION' : s.delivery ? 'SELLER_DELIVERY' : 'TRANSPORTER');
  const set = (s, patch) => setFu((x) => ({ ...x, [s.id]: { ...x[s.id], method: method(s), ...patch } }));
  const fee = (s) => (method(s) === 'SELLER_DELIVERY' ? s.delivery_fee ?? null : method(s) === 'COLLECTION' ? 0 : null);
  // only what is known is added up: a delivery fee the shop did not publish, and any transporter's price, are never guessed
  const knownTotal = goods + (shops || []).reduce((a, s) => a + (fee(s) ?? 0), 0);
  const unknownFee = (shops || []).some((s) => fee(s) == null);
  const missing = (shops || []).some((s) => (NEEDS_ADDRESS.includes(method(s)) && (fu[s.id]?.address || '').trim().length < 5) || (method(s) === 'TRANSPORTER' && !fu[s.id]?.transporter_id));
  const submit = async (expected) => {
    setBusy(true); setErr(null);
    try {
      const fulfilment = Object.fromEntries((shops || []).map((s) => [s.id, { method: method(s), address: fu[s.id]?.address, transporter_id: method(s) === 'TRANSPORTER' ? fu[s.id]?.transporter_id : undefined }]));
      const r = await api.checkout({ reference: ref.current, lines: basket.map((l) => ({ listing_id: l.listing_id, qty: l.qty })), fulfilment, name, phone, note, expectedTotal: expected });
      clear(); nav('/orders?placed=' + r.checkout_ref);
    } catch (e) {
      if (e.code === 'P0414') setShown(e.message);
      else if (e.code === 'P0412') setErr(t('Something in your basket is no longer available. Review your basket and try again.'));
      else if (e.code === '42501') setErr(t('Please sign in to place your order.'));
      else setErr(e.message || t('Could not place the order. Nothing was charged; please try again.'));
    } finally { setBusy(false); }
  };
  const opt = (s, m, ok, label, hint) => (
    <label className={'chan' + (method(s) === m ? ' on' : '') + (ok ? '' : ' off')}>
      <input type="radio" name={'m' + s.id} disabled={!ok} checked={method(s) === m} onChange={() => set(s, { method: m })} />
      <span><b>{label}</b><br /><span className="muted small">{ok ? hint : t('Not offered by this shop')}</span></span>
    </label>
  );
  return (
    <main className="page">
      <h1>{t('Checkout')}</h1>
      {(shops || []).map((s) => (
        <section className="card" key={s.id}><h2>{s.name}</h2>
          <p className="small muted">{t('How do you want to receive these goods?')}</p>
          <div className="chans">
            {opt(s, 'COLLECTION', s.collection, t('I will collect'), t('Pick up at the shop. Free.'))}
            {opt(s, 'SELLER_DELIVERY', s.delivery, t('The shop delivers'), s.delivery_fee == null ? t('Delivery fee agreed with the shop.') : s.delivery_fee === 0 ? t('Free delivery.') : t('Delivery fee {fee}.', { fee: kes(s.delivery_fee) }))}
            {opt(s, 'TRANSPORTER', s.collection, t('My own transporter'), t('Choose an approved transporter. You agree the transport price with them. They are responsible for the goods once they leave the shop.'))}
          </div>
          {NEEDS_ADDRESS.includes(method(s)) && <input placeholder={t('Delivery address, e.g. house, estate, landmark')} aria-label={t('Delivery address for {shop}', { shop: s.name })} value={fu[s.id]?.address || ''} onChange={(e) => set(s, { address: e.target.value })} />}
          {method(s) === 'TRANSPORTER' && <TransporterPicker sellerId={s.id} value={fu[s.id]?.transporter_id} onPick={(id) => set(s, { transporter_id: id })} />}
        </section>))}
      <section className="card"><h2>{t('Your details')}</h2>
        <input placeholder={t('Your name')} aria-label={t('Your name')} value={name} onChange={(e) => setName(e.target.value)} />
        <input placeholder={t('Phone, e.g. 0712 345 678')} aria-label={t('Phone')} inputMode="tel" value={phone} onChange={(e) => setPhone(e.target.value)} />
        <input placeholder={t('Note to the shop (optional)')} aria-label={t('Note')} value={note} onChange={(e) => setNote(e.target.value)} />
      </section>
      <p className="row strong big2"><span>{unknownFee ? t('Total (before transport or delivery fees not yet known)') : t('Total')}</span><span>{kes(knownTotal)}</span></p>
      <p className="muted small">{t('Payment is arranged with each shop; Umova Market does not take payment in this version.')}</p>
      {shown && <div className="warn" role="alert">{t('Prices changed.')} {shown} <button className="btn green" onClick={() => { setShown(null); submit(null); }}>{t('Accept new prices and order')}</button></div>}
      {err && <p className="warn" role="alert">{err}</p>}
      {missing && <p className="small muted">{t('Enter an address, and choose a transporter where you picked one, to continue.')}</p>}
      <button className="btn orange wide" disabled={busy || !shops || missing} onClick={() => submit(knownTotal)}>{busy ? t('Placing order…') : t('Place order')}</button>
    </main>
  );
}
