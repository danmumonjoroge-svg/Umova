// src/pos-erp/components/network/OrderSheet.jsx
// Place an order from one offer: quantity -> delivery/collection -> note -> send. One short sheet, phone first.
//
// Safe-retry rules (the database enforces them too):
//   * the order carries a reference made when the sheet opens; the SAME request retried reuses it (no duplicate order),
//     a CHANGED request gets a new one;
//   * if the internet drops while sending we cannot know whether the supplier received it, so the form locks and we say
//     so plainly ("check My Orders before sending again") -- we never claim success and never silently resend something different;
//   * the price shown is only an estimate. The server re-checks price, minimum and stock when you send.
import React, { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { CheckCircle2, Loader2, Minus, Plus, Send, Truck, Store } from 'lucide-react';
import Sheet, { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, KeyValues, primaryBtn, ghostBtn } from './networkKit';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { estTotal, money, mapNetworkError, newClientRef, orderSignature, problemText, qtyText } from '../../utils/networkHelpers';

export default function OrderSheet({ offer, onClose }) {
  const moq = Number(offer.min_order_qty) || 1;
  const [qty, setQty] = useState(String(moq));
  const [method, setMethod] = useState('DELIVERY');
  const [address, setAddress] = useState('');
  const [note, setNote] = useState('');
  const [price, setPrice] = useState(offer.price);          // always the SERVER's price for this quantity (network_quote_offer)
  const [quote, setQuote] = useState(null);                  // { problem, qty_needed, tier_min_qty, price_is_special } for the quantity typed
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const [unsure, setUnsure] = useState(false);               // sent, answer unknown (connection dropped)
  const [done, setDone] = useState(null);
  const ref = useRef({ sig: null, id: newClientRef() });
  // The platform's delivery price (phase59). Asked only for DELIVERY and only when the buyer has a saved place. If it cannot be worked out
  // (not set up, no distance, no weight...) the order simply carries the supplier's own delivery fee as before: only ONE delivery price is ever shown.
  const [placeId, setPlaceId] = useState(null);
  const [dq, setDq] = useState(null);                        // the server's delivery quote when it said ok
  useEffect(() => {
    let live = true;
    networkService.myLocations().then((l) => { if (live && Array.isArray(l) && l.length) setPlaceId(l[0].id); }).catch(() => {});
    return () => { live = false; };
  }, []);
  const askQuote = (isLive = () => true) => networkService.quoteDelivery({ lines: [{ offerId: offer.offer_id, qty: Number(qty) }], destLocationId: placeId })
    .then((r) => { if (isLive()) setDq(r && r.ok ? r : null); }).catch(() => { if (isLive()) setDq(null); });
  useEffect(() => {
    setDq(null);
    if (method !== 'DELIVERY' || !placeId || !(Number(qty) > 0)) return undefined;
    let live = true;
    const t = setTimeout(() => { askQuote(() => live); }, 400);
    return () => { live = false; clearTimeout(t); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [method, placeId, qty, offer.offer_id]);

  const q = Number(qty);
  const useQuote = method === 'DELIVERY' && !!dq;
  const total = useQuote ? Number(dq.landed_total) : estTotal(price, q, offer.delivery_fee, method);
  const locked = busy || unsure;

  // ask the server for the real price whenever the quantity settles (tier prices depend on it); offline keeps the last answer
  useEffect(() => {
    if (!(q > 0)) return undefined;
    let live = true;
    const t = setTimeout(() => {
      networkService.quote(offer.offer_id, q).then((r) => { if (live) { setPrice(r.price); setQuote(r); } }).catch(() => {});
    }, 300);
    return () => { live = false; clearTimeout(t); };
  }, [q, offer.offer_id]);

  const bump = (d) => setQty(String(Math.max(moq, Math.round(((Number(qty) || moq) + d) * 1000) / 1000)));

  const send = singleFlight(`net-order-${ref.current.id}`, async () => {
    setErr(null);
    if (!(q >= moq)) return setErr({ message: `The minimum order is ${qtyText(moq)}.` });
    if (quote?.problem === 'NOT_MULTIPLE') return setErr({ message: problemText(quote.problem, quote.qty_needed) });
    if (method === 'DELIVERY' && !address.trim()) return setErr({ message: 'Enter where the goods should be delivered.' });
    const sig = orderSignature({ offerId: offer.offer_id, qty: q, method, address, note, quoteId: useQuote ? dq.quote_id : null });
    if (ref.current.sig !== sig) ref.current = { sig, id: ref.current.sig === null ? ref.current.id : newClientRef() };
    setBusy(true);
    try {
      const res = useQuote
        ? await networkService.submitQuotedOrder({ clientRef: ref.current.id, lines: [{ offer_id: offer.offer_id, quantity: q }], quoteId: dq.quote_id, address, note, expectedTotal: total })
        : await networkService.submitOrder({ clientRef: ref.current.id, lines: [{ offer_id: offer.offer_id, quantity: q }], method, address, note, expectedTotal: total });
      setDone(res);
    } catch (e) {
      const m = mapNetworkError(e);
      if (String(e?.code) === 'P0414') askQuote();   // the quote no longer fits (expired, prices moved): ask again; the buyer taps Send once more
      if (m.kind === 'price_changed' && m.newTotal != null && q > 0) {
        const fee = method === 'COLLECTION' ? 0 : useQuote ? Number(dq.delivery_charged || 0) : Number(offer.delivery_fee || 0);
        setPrice(Math.round(((m.newTotal - fee) / q) * 100) / 100);   // show the new price; the buyer must tap Send again
      }
      if (m.unsure) setUnsure(true);
      setErr(m);
    } finally { setBusy(false); }
  });

  if (done) {
    return (
      <Sheet title="Order sent" onClose={onClose}>
        <div className="text-center py-2">
          <CheckCircle2 size={40} className="mx-auto text-[#1F6B45]" />
          <p className="mt-2 text-sm text-[#4B5646]">Your order reference is</p>
          <p className="text-xl font-extrabold text-[#23382B] tracking-wide break-all">{done.order_ref}</p>
        </div>
        <Notice tone="gold">Waiting for {offer.supplier_name} to confirm. Nothing is reserved for you until they do.</Notice>
        <div className="space-y-2">
          <Link to="/pos/network/orders" className={primaryBtn} onClick={onClose}>See my orders</Link>
          <button type="button" className={ghostBtn} onClick={onClose}>Keep looking</button>
        </div>
      </Sheet>
    );
  }

  return (
    <Sheet title="Order" onClose={onClose}>
      <p className="text-[15px] font-bold text-[#23382B] break-words">{offer.product_name}</p>
      <p className="text-[12px] text-[#6F7461] mb-3">from {offer.supplier_name}</p>

      {err && <Notice tone={err.kind === 'offline' ? 'gold' : 'bad'}>{err.message}</Notice>}
      {unsure && (
        <Notice tone="gold">
          We could not tell if your order was received. <Link to="/pos/network/orders" className="underline font-semibold" onClick={onClose}>Check My Orders</Link> before
          sending again, or tap Send to try the same order once more. It cannot be sent twice.
        </Notice>
      )}

      <Field label={`How many${offer.unit ? ` (${offer.unit})` : ''}?`} hint={quote?.problem ? problemText(quote.problem, quote.qty_needed) : moq > 1 ? `Minimum order: ${qtyText(moq)}` : null}>
        <div className="flex items-stretch gap-2">
          <button type="button" aria-label="Less" disabled={locked} onClick={() => bump(-1)} className="w-12 min-h-[48px] rounded-xl border border-[#E3DBB8] bg-white flex items-center justify-center text-[#1F6B45] disabled:opacity-50"><Minus size={18} /></button>
          <input inputMode="decimal" value={qty} disabled={locked} onChange={(e) => setQty(e.target.value.replace(/[^0-9.]/g, ''))} className={`${fieldClass} text-center text-lg font-bold`} />
          <button type="button" aria-label="More" disabled={locked} onClick={() => bump(1)} className="w-12 min-h-[48px] rounded-xl border border-[#E3DBB8] bg-white flex items-center justify-center text-[#1F6B45] disabled:opacity-50"><Plus size={18} /></button>
        </div>
      </Field>

      <div className="grid grid-cols-2 gap-2 mb-3">
        {[['DELIVERY', 'Deliver to me', Truck], ['COLLECTION', 'I will collect', Store]].map(([k, label, Icon]) => (
          <button key={k} type="button" disabled={locked} onClick={() => setMethod(k)}
            className={`min-h-[48px] rounded-xl border text-[13px] font-semibold flex items-center justify-center gap-2 ${method === k ? 'bg-[#E3F1E7] border-[#1F6B45] text-[#1B5138]' : 'bg-white border-[#E3DBB8] text-[#5E6350]'}`}>
            <Icon size={16} /> {label}
          </button>
        ))}
      </div>
      {method === 'DELIVERY' && (
        <Field label="Delivery address"><input value={address} disabled={locked} onChange={(e) => setAddress(e.target.value)} placeholder="Town, street, landmark" className={fieldClass} /></Field>
      )}
      <Field label="Note for the supplier (optional)"><input value={note} disabled={locked} onChange={(e) => setNote(e.target.value)} className={fieldClass} /></Field>

      <KeyValues rows={[
        { label: 'Price each', value: price == null ? 'Supplier will quote' : money(price) },
        quote?.tier_min_qty ? { label: 'Quantity discount', value: `applies from ${qtyText(quote.tier_min_qty)}` } : null,
        useQuote ? { label: 'Delivery', value: Number(dq.delivery_charged) > 0 ? money(dq.delivery_charged) : 'Free' } : null,
        !useQuote && method === 'DELIVERY' && Number(offer.delivery_fee) > 0 ? { label: 'Delivery fee', value: money(offer.delivery_fee) } : null,
        useQuote && dq.landed_per_unit != null ? { label: 'Cost each, delivered', value: money(dq.landed_per_unit) } : null,
        { label: useQuote ? 'Total with delivery' : 'Estimated total', value: total == null ? 'Supplier will confirm' : money(total) },
      ]} />
      <p className="text-[11px] text-[#8B8766] mb-3">{useQuote ? 'The delivery price is worked out by Umova and held for a short time. The supplier confirms what is in stock.' : 'This is an estimate. The supplier confirms the final price and what is in stock.'}</p>

      <button type="button" className={primaryBtn} disabled={busy} onClick={send}>
        {busy ? <Loader2 size={16} className="animate-spin" /> : <Send size={16} />} {busy ? 'Sending…' : unsure ? 'Try sending again' : 'Send order'}
      </button>
    </Sheet>
  );
}
