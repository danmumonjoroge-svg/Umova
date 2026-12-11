// src/pos-erp/components/network/PublishSheet.jsx
// Publish ONE existing item to the network (or change its offer). Shared by My Offers and the My Items screen.
// Only what the owner chooses here becomes visible to other businesses; the item's own selling price, cost and SKU stay private.
import React, { useEffect, useState } from 'react';
import { ChevronDown, Loader2, Plus, Send, Trash2 } from 'lucide-react';
import Sheet, { fieldClass } from '../workspace/Sheet';
import { Notice } from '../CardKit';
import { Field, primaryBtn } from './networkKit';
import CatalogueMatch from './CatalogueMatch';
import { networkService } from '../../services/networkService';
import { singleFlight } from '../../utils/singleFlight';
import { mapNetworkError, parseLoadInput, rowsFromTiers, tiersFromRows } from '../../utils/networkHelpers';

const Toggle = ({ on, onChange, title, hint }) => (
  <button type="button" onClick={() => onChange(!on)} className="w-full flex items-center justify-between gap-3 text-left min-h-[52px] py-2 border-b border-[#F0EACF]">
    <span className="min-w-0"><span className="block text-[13px] font-semibold text-[#23382B]">{title}</span>{hint && <span className="block text-[11px] text-[#8B8766]">{hint}</span>}</span>
    <span className={`shrink-0 w-11 h-6 rounded-full p-0.5 transition-colors ${on ? 'bg-[#1F6B45]' : 'bg-[#D8D3B8]'}`}><span className={`block w-5 h-5 rounded-full bg-white transition-transform ${on ? 'translate-x-5' : ''}`} /></span>
  </button>
);

/** product: { id, name, selling_price?, wholesale_price? }   offer: an existing network offer (to edit) or null */
export default function PublishSheet({ product, offer, onClose, onSaved }) {
  const suggested = offer?.network_price ?? product.wholesale_price ?? product.selling_price ?? '';
  const [priceMode, setPriceMode] = useState(offer?.price_mode || 'SHOW');
  const [price, setPrice] = useState(suggested === '' ? '' : String(suggested));
  const [minQty, setMinQty] = useState(String(offer?.min_order_qty ?? 1));
  const [showStock, setShowStock] = useState(offer?.show_stock ?? true);
  const [newBuyers, setNewBuyers] = useState(offer?.accept_new_buyers ?? true);
  const [more, setMore] = useState(false);
  const [days, setDays] = useState(offer?.delivery_days == null ? '' : String(offer.delivery_days));
  const [fee, setFee] = useState(String(offer?.delivery_fee ?? 0));
  const [areas, setAreas] = useState((offer?.delivery_areas || []).join(', '));
  const [notes, setNotes] = useState(offer?.notes || '');
  const [shared, setShared] = useState(offer?.catalogue || null);   // the shared catalogue product this offer is (optional)
  // quantity discounts: "from this many, this price each, for every unit". The server checks every rule and says what is wrong.
  const [tiers, setTiers] = useState(rowsFromTiers(offer?.price_breaks));
  const [multiple, setMultiple] = useState(offer?.order_multiple == null ? '' : String(offer.order_multiple));
  const [validFrom, setValidFrom] = useState(offer?.valid_from || '');
  const [validUntil, setValidUntil] = useState(offer?.valid_until || '');
  const [terms, setTerms] = useState(offer?.delivery_terms || '');
  const [packs, setPacks] = useState(offer?.units_per_sell_unit && Number(offer.units_per_sell_unit) !== 1 ? String(offer.units_per_sell_unit) : '');
  // weight and size of ONE selling unit, used to price delivery. Empty = use what the shared product says (if anything).
  const [kg, setKg] = useState('');
  const [m3, setM3] = useState('');
  const [loadTouched, setLoadTouched] = useState(false);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState(null);
  const offerIdForLoad = offer?.offer_id;
  useEffect(() => {
    if (!offerIdForLoad) return undefined;
    let live = true;
    networkService.offerLoad(offerIdForLoad).then((l) => { if (live && l) { setKg(l.offer_weight_kg == null ? '' : String(l.offer_weight_kg)); setM3(l.offer_volume_m3 == null ? '' : String(l.offer_volume_m3)); } }).catch(() => {});
    return () => { live = false; };
  }, [offerIdForLoad]);
  const setTier = (i, k, v) => setTiers((ts) => ts.map((t, j) => (j === i ? { ...t, [k]: v } : t)));

  const save = singleFlight(`publish-${product.id}`, async () => {
    setErr(null);
    if (priceMode === 'SHOW' && !(Number(price) > 0)) return setErr('Enter a price, or choose "Let buyers ask".');
    if (!(Number(minQty) > 0)) return setErr('The smallest order must be more than zero.');
    const w = parseLoadInput(kg, 'Weight', 100000); if (w.error) return setErr(w.error);
    const v = parseLoadInput(m3, 'Size', 1000); if (v.error) return setErr(v.error);
    setBusy(true);
    try {
      const res = await networkService.publishOffer({
        productId: product.id, priceMode, price, minQty, showStock, acceptNewBuyers: newBuyers, days, fee,
        areas: areas.split(',').map((a) => a.trim()).filter(Boolean), notes: notes.trim(), networkProductId: shared?.id || null,
        priceBreaks: priceMode === 'SHOW' ? tiersFromRows(tiers) : [],
      });
      const offerId = res?.offer_id || offer?.offer_id;
      const hadTerms = offer && (offer.order_multiple != null || offer.valid_from || offer.valid_until || offer.delivery_terms || Number(offer.units_per_sell_unit) > 1);
      if (offerId && (hadTerms || multiple || validFrom || validUntil || terms.trim() || packs)) {
        await networkService.setOfferTerms(offerId, { orderMultiple: multiple, validFrom, validUntil, deliveryTerms: terms.trim(), unitsPerSellUnit: packs });
      }
      if (offerId && loadTouched) await networkService.setOfferLoad(offerId, w.value, v.value);
      // choosing "none" on an already linked offer is a separate, explicit action (publish alone never removes a link)
      if (!shared && offer?.network_product_id) await networkService.linkOffer(offer.offer_id, null);
      onSaved?.();
      onClose();
    } catch (e) { setErr(mapNetworkError(e).message); } finally { setBusy(false); }
  });

  return (
    <Sheet title={offer ? 'Change offer' : 'Publish to Network'} onClose={onClose}>
      <p className="text-[15px] font-bold text-[#23382B] break-words">{product.name}</p>
      <p className="text-[12px] text-[#6F7461] mb-3">Other businesses will see only what you choose below.</p>
      {err && <Notice tone="bad">{err}</Notice>}

      <CatalogueMatch itemName={product.name} barcode={product.barcode || null} value={shared} onChange={setShared} />

      <div className="grid grid-cols-2 gap-2 mb-3">
        {[['SHOW', 'Show my price'], ['REQUEST', 'Let buyers ask']].map(([k, l]) => (
          <button key={k} type="button" onClick={() => setPriceMode(k)} className={`min-h-[48px] rounded-xl border text-[13px] font-semibold ${priceMode === k ? 'bg-[#E3F1E7] border-[#1F6B45] text-[#1B5138]' : 'bg-white border-[#E3DBB8] text-[#5E6350]'}`}>{l}</button>
        ))}
      </div>
      {priceMode === 'SHOW' && (
        <Field label="Price for other businesses (KES)" hint="This is separate from your shop price. Only this one is shown."><input inputMode="decimal" value={price} onChange={(e) => setPrice(e.target.value.replace(/[^0-9.]/g, ''))} className={fieldClass} /></Field>
      )}
      <Field label="Smallest order"><input inputMode="decimal" value={minQty} onChange={(e) => setMinQty(e.target.value.replace(/[^0-9.]/g, ''))} className={fieldClass} /></Field>
      {priceMode === 'SHOW' && (
        <div className="mb-3">
          <p className="text-[12px] font-bold text-[#4B5646] mb-1">Quantity discounts <span className="font-normal text-[#8B8766]">(optional)</span></p>
          <p className="text-[11px] text-[#8B8766] mb-1.5">From a bigger quantity, every unit costs less. Each discount must be lower than the one before.</p>
          {tiers.map((t, i) => (
            <div key={i} className="flex items-center gap-1.5 mb-1.5">
              <input aria-label="From quantity" inputMode="decimal" placeholder="From qty" value={t.minQty} onChange={(e) => setTier(i, 'minQty', e.target.value.replace(/[^0-9.]/g, ''))} className={`${fieldClass} min-w-0 flex-1`} />
              <input aria-label="Price each" inputMode="decimal" placeholder="Price each" value={t.price} onChange={(e) => setTier(i, 'price', e.target.value.replace(/[^0-9.]/g, ''))} className={`${fieldClass} min-w-0 flex-1`} />
              <button type="button" aria-label="Remove discount" onClick={() => setTiers((ts) => ts.filter((_, j) => j !== i))} className="shrink-0 w-10 min-h-[44px] rounded-xl border border-[#E3DBB8] bg-white flex items-center justify-center text-[#A3352A]"><Trash2 size={16} /></button>
            </div>
          ))}
          {tiers.length < 10 && <button type="button" onClick={() => setTiers((ts) => [...ts, { minQty: '', price: '', validFrom: '', validUntil: '' }])} className="inline-flex items-center gap-1 text-[12px] font-semibold text-[#1F6B45] min-h-[32px]"><Plus size={14} /> Add a discount</button>}
        </div>
      )}
      <Toggle on={showStock} onChange={setShowStock} title="Show if it is in stock" hint="Buyers see In stock / Low / Out. Never your exact count." />
      <Toggle on={newBuyers} onChange={setNewBuyers} title="Take orders from new businesses" hint="Turn off to sell only to businesses you have connected with." />

      <button type="button" onClick={() => setMore((m) => !m)} className="mt-3 mb-2 inline-flex items-center gap-1.5 text-[12px] font-semibold text-[#1F6B45] min-h-[32px]">More options <ChevronDown size={14} className={more ? 'rotate-180' : ''} /></button>
      {more && (
        <div>
          <Field label="Delivery time (days)"><input inputMode="numeric" value={days} onChange={(e) => setDays(e.target.value.replace(/[^0-9]/g, ''))} placeholder="Leave empty if it varies" className={fieldClass} /></Field>
          <Field label="Delivery fee (KES)"><input inputMode="decimal" value={fee} onChange={(e) => setFee(e.target.value.replace(/[^0-9.]/g, ''))} className={fieldClass} /></Field>
          <Field label="Areas you deliver to" hint="Separate with commas"><input value={areas} onChange={(e) => setAreas(e.target.value)} placeholder="Kikuyu, Kabete, Limuru" className={fieldClass} /></Field>
          <Field label="Note for buyers"><input value={notes} onChange={(e) => setNotes(e.target.value)} className={fieldClass} /></Field>
          <Field label="Sold in multiples of" hint="For example 6 if you only sell by the half-dozen. Leave empty for any quantity."><input inputMode="decimal" value={multiple} onChange={(e) => setMultiple(e.target.value.replace(/[^0-9.]/g, ''))} className={fieldClass} /></Field>
          <Field label="Items in one selling unit" hint="For example 2 if one unit is a 2-pack. Leave empty if it is one."><input inputMode="decimal" value={packs} onChange={(e) => setPacks(e.target.value.replace(/[^0-9.]/g, ''))} className={fieldClass} /></Field>
          <Field label="Offer starts"><input type="date" value={validFrom} onChange={(e) => setValidFrom(e.target.value)} className={fieldClass} /></Field>
          <Field label="Offer ends"><input type="date" value={validUntil} onChange={(e) => setValidUntil(e.target.value)} className={fieldClass} /></Field>
          <Field label="Weight of one unit (kg)" hint="Used to price delivery. Leave empty to use the shared product's weight."><input inputMode="decimal" value={kg} onChange={(e) => { setKg(e.target.value.replace(/[^0-9.,]/g, '')); setLoadTouched(true); }} className={fieldClass} /></Field>
          <Field label="Size of one unit (cubic metres)" hint="Length x width x height in metres, for example 0.02."><input inputMode="decimal" value={m3} onChange={(e) => { setM3(e.target.value.replace(/[^0-9.,]/g, '')); setLoadTouched(true); }} className={fieldClass} /></Field>
          <Field label="Delivery terms"><input value={terms} maxLength={500} onChange={(e) => setTerms(e.target.value)} placeholder="e.g. Free delivery above KES 20,000" className={fieldClass} /></Field>
        </div>
      )}
      <button type="button" className={`${primaryBtn} mt-2`} disabled={busy} onClick={save}>{busy ? <Loader2 size={16} className="animate-spin" /> : <Send size={16} />} {offer ? 'Save changes' : 'Publish'}</button>
    </Sheet>
  );
}
